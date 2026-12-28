package com.shinsaikou.engine

import android.content.Context
import com.shinsaikou.domain.preferences.ExtensionsPreferences
import com.shinsaikou.extensions.ExtensionManager
import com.shinsaikou.extensions.model.Extension
import com.shinsaikou.extensions.repo.ExtensionRepoClient
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.first
import kotlinx.serialization.Serializable
import org.jsoup.Jsoup
import org.jsoup.parser.Parser
import tachiyomi.core.common.preference.getAndSet
import tachiyomi.domain.extension.model.ExtensionStore
import java.io.File
import java.net.URLDecoder

/**
 * Brings over what the engine before this one kept: catalogs, trust, the sources' settings and
 * cookies at once, and the extensions themselves from their catalogs, because the old files were
 * stored without their signatures and can't be checked any more.
 */
internal class PreviousEngine(
    private val data: File,
    private val application: PhoneApplication,
    private val stores: StoreFile,
    private val preferences: ExtensionsPreferences,
    private val cookies: CookieStore,
) {
    @Serializable
    private class OldRepo(
        val indexUrl: String,
        val name: String = "",
        val badgeLabel: String = "",
        val signingKeyFingerprint: String = "",
        val website: String = "",
        val discord: String? = null,
        val isLegacy: Boolean = false,
        val extensionListUrl: String? = null,
    )

    @Serializable
    private class OldExtension(val pkgName: String)

    private val state = File(data, "state")
    private val settings = File(data, "compat/settings")

    /** Packages still to be installed again, one to a line. */
    private val missing = File(data, "reinstall.txt")

    fun bringOver() {
        if (!state.isDirectory && !settings.isDirectory) return
        step("catalogs") {
            read<List<OldRepo>>("repos.json").orEmpty().forEach {
                stores.put(
                    ExtensionStore(
                        it.indexUrl, it.name, it.badgeLabel, it.signingKeyFingerprint,
                        ExtensionStore.Contact(it.website, it.discord), it.isLegacy, it.extensionListUrl,
                    ),
                )
            }
        }
        step("trust") {
            val trusted = read<List<String>>("trust.json").orEmpty()
            if (trusted.isNotEmpty()) preferences.trustedExtensions.getAndSet { it + trusted }
        }
        step("settings") {
            settings.listFiles { file -> file.extension == "xml" }.orEmpty().forEach { file ->
                val name = URLDecoder.decode(file.nameWithoutExtension, Charsets.UTF_8)
                if (name == COOKIES) bringCookies(file) else if (name.startsWith("source_")) bringSettings(name, file)
            }
        }
        var kept = true
        // The old list goes last, below. When it is gone already, the new one was made from it.
        step("extensions") {
            val installed = read<List<OldExtension>>("installed.json")
            if (installed != null) kept = write(missing, installed.map { it.pkgName })
        }
        // An app that is stopped here, or has no room to write, starts over with the old files.
        if (!listOf(stores.flush(), cookies.isWritten(), application.flushSettings(), kept).all { it }) return
        listOf(File(data, "compat"), File(data, "extensions"), File(data, "icons"), state).forEach { it.deleteRecursively() }
    }

    private fun write(file: File, lines: List<String>): Boolean =
        StoredFile(file).run {
            write { lines.joinToString("\n") }
            flush()
        }

    private inline fun <reified T> read(name: String): T? =
        File(state, name).takeIf { it.isFile }?.let { EngineJson.decodeFromString<T>(it.readText()) }

    /** What can't be read is left behind; it must not keep the rest from coming over. */
    private inline fun step(what: String, bring: () -> Unit) {
        try {
            bring()
        } catch (e: Exception) {
            android.util.Log.e("PreviousEngine", "The old $what could not be read", e)
        }
    }

    /** Java's own list of names and values. A set was written as its size and one entry per member. */
    private fun entries(file: File): Pair<Map<String, String>, Map<String, Set<String>>> {
        val all = Jsoup.parse(file.readText(), "", Parser.xmlParser()).select("entry")
            .associateTo(LinkedHashMap()) { it.attr("key") to it.wholeText() }
        val sets = LinkedHashMap<String, Set<String>>()
        for ((key, size) in all.toMap()) {
            val name = key.removeSuffix(".size").takeIf { it != key } ?: continue
            val members = (0 until (size.toIntOrNull() ?: continue)).map { all["$name.$it"] ?: return@map null }
            if (members.any { it == null }) continue
            sets[name] = members.filterNotNull().toSet()
            all.remove(key)
            members.indices.forEach { all.remove("$name.$it") }
        }
        return all to sets
    }

    private fun bringSettings(name: String, file: File) {
        val (values, sets) = entries(file)
        val editor = application.getSharedPreferences(name, Context.MODE_PRIVATE).edit()
        values.forEach { (key, value) ->
            when (val flag = value.toBooleanStrictOrNull()) {
                null -> editor.putString(key, value)
                else -> editor.putBoolean(key, flag)
            }
        }
        sets.forEach { (key, value) -> editor.putStringSet(key, value) }
        editor.apply()
    }

    private fun bringCookies(file: File) {
        entries(file).second.forEach { (domain, lines) ->
            lines.forEach { cookies.setCookie("https://${domain.removePrefix(".")}/", it) }
        }
    }

    /**
     * Installs the old extensions again, now or at a later start when their catalog can't be read.
     * [changed] is called after each one, since nobody asked for it and is waiting for the answer.
     */
    suspend fun reinstall(manager: ExtensionManager, extensions: Extensions, client: ExtensionRepoClient, changed: () -> Unit) {
        val wanted = missing.takeIf { it.isFile }?.readLines()?.filter { it.isNotBlank() } ?: return
        manager.isInitialized.first { it }
        val left = (wanted - manager.packagesOnDisk()).toMutableList()
        suspend fun offers(): Map<String, Extension.Available> {
            if (left.isNotEmpty()) extensions.available(OfferParams())
            return manager.availableExtensions.value.associateBy { it.packageName }
        }
        var offers = offers()
        if (left.any { it !in offers } && followMoved(client)) offers = offers()
        for (packageName in left.toList()) {
            val offer = offers[packageName] ?: continue
            try {
                extensions.installNow(offer)
                left -= packageName
                write(missing, left)
                changed()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                android.util.Log.w("PreviousEngine", "An extension could not be installed again", e)
            }
        }
        // One that no catalog lists any more would be asked for at every start.
        if (left.isEmpty() || offers.isNotEmpty() && left.none { it in offers }) missing.delete()
    }

    /**
     * Catalogs have been leaving their old list behind for a newer one in the same folder. A row
     * that still names the old list is moved along when the newer one is there and has the same key.
     */
    private suspend fun followMoved(client: ExtensionRepoClient): Boolean {
        var moved = false
        for (store in stores.getAll()) {
            val folder = OLD_LISTS.firstOrNull { store.indexUrl.endsWith(it) }?.let { store.indexUrl.removeSuffix(it) } ?: continue
            if (client.fetch(store.indexUrl).isSuccess) continue
            val found = client.fetch("$folder/index.pb").getOrNull()?.store ?: continue
            if (store.signingKey.isBlank() || found.signingKey != store.signingKey) continue
            stores.remove(store.indexUrl)
            stores.put(found)
            moved = true
        }
        return moved
    }

    private companion object {
        const val COOKIES = "cookie_store"
        val OLD_LISTS = listOf("/index.min.json", "/repo.json")
    }
}
