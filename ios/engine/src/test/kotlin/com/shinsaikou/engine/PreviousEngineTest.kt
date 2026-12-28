package com.shinsaikou.engine

import com.shinsaikou.domain.preferences.ExtensionsPreferences
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import tachiyomi.core.common.preference.AndroidPreferenceStore
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class PreviousEngineTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private val data get() = File(folder, "data")

    private fun write(path: String, text: String) = File(data, path).apply { parentFile.mkdirs() }.writeText(text)

    private fun properties(vararg entries: Pair<String, String>) = entries.joinToString(
        "",
        """<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<!DOCTYPE properties SYSTEM "http://java.sun.com/dtd/properties.dtd">
<properties>""",
        "</properties>",
    ) { (key, value) -> """<entry key="$key">${value.replace("&", "&amp;").replace("<", "&lt;")}</entry>""" }

    private fun repo(url: String, key: String) =
        """{"indexUrl":"$url","name":"Old","badgeLabel":"O","signingKeyFingerprint":"$key","website":"https://example.com","isLegacy":true}"""

    private fun await(what: String, done: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
        while (!done()) {
            check(System.nanoTime() < deadline) { "Never happened: $what" }
            Thread.sleep(10)
        }
    }

    private fun DesktopEngine.catalogs(): List<String> =
        call<List<JsonObject>>("repo.list").map { it.getValue("indexUrl").jsonPrimitive.content }

    private fun settings(name: String) = StoredPreferences(File(data, "settings/$name.json"))

    private val reinstall get() = File(data, "reinstall.txt")

    private val catalog = "https://example.com/list/index.pb"

    private fun layOut() {
        write("state/repos.json", "[${repo(catalog, "key")}]")
        write("state/trust.json", """["com.example.reader:1:abc"]""")
        write("state/installed.json", """[{"pkgName":"com.example.reader","extra":1},{"pkgName":"com.example.second"}]""")
        write(
            "compat/settings/source_123.xml",
            properties(
                "adult" to "true",
                "quiet" to "false",
                "count" to "12",
                "text" to "a & <b>",
                "genres.size" to "2",
                "genres.0" to "drama",
                "genres.1" to "comedy",
                // Looks like a set with a member lost: kept as the two texts it is.
                "page.size" to "3",
                "page.0" to "x",
            ),
        )
        write("compat/settings/cookie_store.xml", properties("example.com.size" to "1", "example.com.0" to "session=abc; Path=/"))
        write("compat/settings/unrelated.xml", properties("a" to "b"))
        write("extensions/com.example.reader.jar", "old")
        write("icons/com.example.reader.png", "old")
    }

    private fun index(vararg packages: String) = """{"name":"New","badgeLabel":"N","signingKey":"key",
        "contact":{"website":"https://example.com"},"extensionList":{"extensions":[${
        packages.joinToString {
            """{"name":"E","packageName":"$it","resources":{"apkUrl":"a.apk","iconUrl":"i.png"},
            "extensionLib":"1.4","versionCode":1,"versionName":"1.4.1"}"""
        }
    }]}}"""

    private fun cannotReach() = TransportResponse(404, "Not Found", emptyList(), ByteArray(0))

    private fun page(text: String): (TransportRequest) -> TransportResponse =
        { TransportResponse(200, "OK", emptyList(), text.toByteArray()) }

    @Test
    fun everythingComesOverOnceAndTheReinstallWaitsForTheNetwork() {
        layOut()
        val offline = CannedTransport()
        val first = DesktopEngine(folder, offline)
        assertEquals(listOf(catalog), first.catalogs())
        await("the catalog was asked for") { offline.requests.any { it.url == catalog } }
        drainWrites()

        listOf("state", "compat", "extensions", "icons/com.example.reader.png").forEach {
            assertEquals(false, File(data, it).exists(), it)
        }
        val source = settings("source_123")
        assertEquals(
            mapOf(
                "adult" to true,
                "quiet" to false,
                "count" to "12",
                "text" to "a & <b>",
                "genres" to setOf("drama", "comedy"),
                "page.size" to "3",
                "page.0" to "x",
            ),
            source.all,
        )
        assertEquals(12, source.getInt("count", 0))
        assertEquals(false, File(data, "settings/unrelated.json").exists())
        assertEquals("session=abc", CookieStore(File(data, "cookies.json")).getCookie("https://example.com/"))
        val app = PhoneApplication(data, File(folder, "cache"), Packages("1", StoredFile(File(folder, "i")), folder, folder))
        assertEquals(setOf("com.example.reader:1:abc"), ExtensionsPreferences(AndroidPreferenceStore(app)).trustedExtensions.get())
        assertEquals("com.example.reader\ncom.example.second", reinstall.readText())

        // A second start brings nothing more over, so a catalog the reader removed stays removed,
        // but it tries the missing extensions again.
        val changed = settings("source_123")
        changed.edit().putBoolean("adult", false).commit()
        val again = CannedTransport()
        val second = DesktopEngine(folder, again)
        assertEquals(listOf(catalog), second.catalogs())
        drainWrites()
        assertEquals(false, settings("source_123").getBoolean("adult", true))
        await("the second start asked again") { again.requests.any { it.url == catalog } }
        assertEquals(true, reinstall.isFile)

        // A catalog that answers and no longer lists them ends the retrying.
        val online = CannedTransport()
        online.pages[catalog] = page(index("com.example.other"))
        DesktopEngine(folder, online)
        await("the list was given up") { !reinstall.exists() }
    }

    @Test
    fun aCatalogThatMovedIsFollowedOnlyUnderTheSameKey() {
        val moved = "https://example.com/moved"
        val other = "https://example.com/other"
        val unsigned = "https://example.com/unsigned"
        val gone = "https://example.com/gone"
        write(
            "state/repos.json",
            "[" + listOf(
                repo("$moved/index.min.json", "key"),
                repo("$other/repo.json", "another"),
                repo("$unsigned/repo.json", ""),
                repo("$gone/index.min.json", "key"),
            ).joinToString() + "]",
        )
        write("state/installed.json", """[{"pkgName":"com.example.reader"}]""")
        val transport = CannedTransport()
        listOf("$moved/index.min.json", "$other/repo.json", "$unsigned/repo.json", "$gone/index.min.json", "$gone/index.pb")
            .forEach { url -> transport.pages[url] = { cannotReach() } }
        listOf(moved, other, unsigned).forEach { transport.pages["$it/index.pb"] = page(index("com.example.other")) }
        val engine = DesktopEngine(folder, transport)
        await("the list was given up") { !reinstall.exists() && data.isDirectory && !File(data, "state").exists() }
        assertEquals(
            listOf("$gone/index.min.json", "$moved/index.pb", "$other/repo.json", "$unsigned/repo.json"),
            engine.catalogs().sorted(),
        )
    }

    @Test
    fun whatCannotBeReadDoesNotKeepTheRestFromComingOver() {
        layOut()
        write("state/repos.json", "[{")
        write("state/installed.json", "nonsense")
        write("compat/settings/source_9.xml", "<properties><entry")
        val engine = DesktopEngine(folder)
        assertEquals(emptyList<String>(), engine.catalogs())
        drainWrites()
        assertEquals(true, settings("source_123").getBoolean("adult", false))
        assertEquals("session=abc", CookieStore(File(data, "cookies.json")).getCookie("https://example.com/"))
        assertEquals(false, File(data, "state").exists())
    }

    @Test
    fun theOldFilesStayUntilTheNewOnesAreWritten() {
        layOut()
        val gate = CountDownLatch(1)
        val held = StoredFile(File(folder, "held"))
        held.write {
            gate.await(30, TimeUnit.SECONDS)
            ""
        }
        try {
            val app = PhoneApplication(data, File(folder, "cache"), Packages("1", StoredFile(File(folder, "i")), folder, folder))
            val previous = PreviousEngine(
                data, app, StoreFile(File(data, "repos.json")),
                ExtensionsPreferences(AndroidPreferenceStore(app)), CookieStore(File(data, "cookies.json")),
            )
            val bringing = thread { previous.bringOver() }
            bringing.join(3_000)
            // A process that ends here must find the catalogs in one place or the other.
            assert(File(data, "state/repos.json").exists() || File(data, "repos.json").exists())
        } finally {
            gate.countDown()
            held.flush()
        }
    }
}
