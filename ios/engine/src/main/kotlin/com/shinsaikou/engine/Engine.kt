package com.shinsaikou.engine

import android.os.Looper
import com.shinsaikou.core.common.crash.StartMode
import com.shinsaikou.domain.preferences.ExtensionsPreferences
import com.shinsaikou.extensions.ExtensionManager
import com.shinsaikou.extensions.di.InjektBootstrap
import com.shinsaikou.extensions.install.ExtensionInstaller
import com.shinsaikou.extensions.loader.ExtensionLoader
import com.shinsaikou.extensions.loader.LibVersionPolicy
import com.shinsaikou.extensions.loader.LibVersions
import com.shinsaikou.extensions.repo.ExtensionRepoClient
import com.shinsaikou.extensions.store.AddExtensionStore
import com.shinsaikou.extensions.store.UpdateExtensionStores
import com.shinsaikou.extensions.trust.TrustStore
import eu.kanade.tachiyomi.network.JavaScriptEngine
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.coroutines.CoroutineName
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.protobuf.ProtoBuf
import tachiyomi.core.common.preference.AndroidPreferenceStore
import java.io.File

/**
 * The extension engine: the Android app's own extension code, put together by hand on top of the
 * Android layer, and the calls the iPhone app makes to it.
 */
class Engine(
    config: EngineConfig,
    transport: Transport,
    graphics: Platform.Graphics,
    scripts: Platform.Scripts,
    private val emit: (ByteArray) -> Unit,
) {
    private val data = File(config.dataDir)
    private val cache = File(config.cacheDir)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + CoroutineName("engine"))
    private val cookies = CookieStore(File(data, "cookies.json"))
    private val packages = Packages(
        hostVersion = config.appVersion,
        index = StoredFile(File(data, "packages.json")),
        codeFolder = File(cache, "code"),
        iconFolder = File(data, "icons"),
    )
    private val application = PhoneApplication(data, cache, packages)
    internal val rpc = Rpc(scope)

    init {
        Exchange.transport = transport
        Platform.cookies = cookies
        Platform.classPaths = packages
        Platform.graphics = graphics
        Platform.scripts = scripts
        Platform.userAgent = config.userAgent
        Platform.messages = Platform.Messages { text, isLong -> send("host.toast", ToastBody(text, isLong)) }

        val stores = StoreFile(File(data, "repos.json"))
        val preferenceStore = AndroidPreferenceStore(application)
        val preferences = ExtensionsPreferences(preferenceStore)
        val previous = PreviousEngine(data, application, stores, preferences, cookies)
        previous.bringOver()

        // Started here, so the first extension that asks for it doesn't wait for a thread.
        Looper.getMainLooper()
        val network = NetworkHelper(application)
        val json = Json {
            ignoreUnknownKeys = true
            explicitNulls = false
        }
        val bootstrap = InjektBootstrap(application, network, json, ProtoBuf, JavaScriptEngine(application), preferenceStore)
        bootstrap.install()
        val libVersions = LibVersionPolicy(preferences)
        val trust = TrustStore(stores, preferences)
        val loader = ExtensionLoader(application, trust, libVersions, bootstrap)
        val client = ExtensionRepoClient(network, json, ProtoBuf)
        // The app says when to look for updates.
        preferences.autoCheckUpdates.set(false)
        val manager = ExtensionManager(
            loader, trust, client, stores, ExtensionInstaller(application, loader, client),
            preferences, libVersions, StartMode.NORMAL, scope,
        )
        val extensions = Extensions(
            manager, stores, AddExtensionStore(client, stores), UpdateExtensionStores(client, stores), packages, scope,
        ) { send("ext.progress", it) }
        val images = File(cache, "images")
        val sources = Sources(manager, application, images)

        // The app takes each image as it gets it, so what is left is from a call nobody waited for.
        images.deleteRecursively()
        manager.start()
        scope.launch { previous.reinstall(manager, extensions, client) { send("ext.changed", Empty()) } }
        listen(extensions, sources, config.appVersion)
    }

    private inline fun <reified T> send(name: String, body: T) =
        emit(EngineJson.encodeToString(Event(name, body)).encodeToByteArray())

    private fun listen(extensions: Extensions, sources: Sources, version: String) {
        rpc.on<Empty, _>("host.hello") {
            HelloBody(
                protocolVersion = 1,
                hostVersion = version,
                libVersionMin = LibVersions.SUPPORTED.min(),
                libVersionMax = LibVersions.SUPPORTED.max(),
                jvm = "${System.getProperty("java.vm.name")} ${System.getProperty("java.version")}",
                capabilities = listOf("repo.index.pb"),
                engines = mapOf("js" to "javascriptcore", "graphics" to "coregraphics"),
            )
        }
        rpc.on<InitParams, _>("host.init") { params ->
            params.userAgent?.takeIf { it.isNotBlank() }?.let { Platform.userAgent = it }
            Empty()
        }
        rpc.on<CancelParams, _>("rpc.cancel") { rpc.cancel(it.id).let { Empty() } }

        rpc.on<UrlParams, _>("repo.add") { extensions.addRepo(it.url) }
        rpc.on<Empty, _>("repo.list") { extensions.repos() }
        rpc.on<Empty, _>("repo.refresh") { RefreshBody(extensions.refresh()) }
        rpc.on<UrlParams, _>("repo.remove") { extensions.removeRepo(it.url).let { Empty() } }

        rpc.on<OfferParams, _>("ext.listAvailable") { extensions.available(it) }
        rpc.on<Empty, _>("ext.listInstalled") { extensions.installed() }
        rpc.on<InstallParams, _>("ext.install") { extensions.install(it, updates = false) }
        rpc.on<PackageParams, _>("ext.update") { extensions.install(InstallParams(it.pkgName), updates = true) }
        rpc.on<PackageParams, _>("ext.cancelInstall") { extensions.cancelInstall(it.pkgName).let { Empty() } }
        rpc.on<PackageParams, _>("ext.uninstall") { extensions.uninstall(it.pkgName).let { Empty() } }
        rpc.on<TrustParams, _>("ext.trust") { extensions.trust(it) }

        rpc.on<Empty, _>("source.list") { extensions.sources() }
        rpc.on<ListingParams, _>("source.popular") { sources.popular(it) }
        rpc.on<ListingParams, _>("source.latest") { sources.latest(it) }
        rpc.on<SearchParams, _>("source.search") { sources.search(it) }
        rpc.on<SourceParams, _>("source.filters") { sources.filters(it) }
        rpc.on<UpdateParams, _>("source.mangaUpdate") { sources.update(it) }
        rpc.on<TitleParams, _>("source.mangaUrl") { sources.address(it) }
        rpc.on<PagesParams, _>("source.chapterUrl") { sources.address(it) }
        rpc.on<PagesParams, _>("source.pages") { sources.pages(it) }
        rpc.on<ImageParams, _>("source.fetchImage") { sources.image(it) }
        rpc.on<CoverParams, _>("source.fetchCover") { sources.cover(it) }
        rpc.on<SourceParams, _>("source.preferences") { sources.preferences(it) }
        rpc.on<PreferenceParams, _>("source.setPreference") { sources.setPreference(it) }
        rpc.on<Empty, _>("settings.read") { sources.settings() }
        rpc.on<SettingsParams, _>("settings.write") { CountBody(sources.restoreSettings(it.settings)) }

        rpc.on<CookieParams, _>("net.cookies.set") { params ->
            val added = params.cookies.mapNotNull { it.toCookie() }
            cookies.add(added)
            cookies.flush()
            CountBody(added.size)
        }
    }
}
