package com.shinsaikou.engine

import com.shinsaikou.extensions.ExtensionManager
import com.shinsaikou.extensions.loader.LoadResult
import com.shinsaikou.extensions.model.Extension
import com.shinsaikou.extensions.model.InstallFailedException
import com.shinsaikou.extensions.repo.RepoRefreshException
import com.shinsaikou.extensions.store.AddExtensionStore
import com.shinsaikou.extensions.store.UpdateExtensionStores
import com.shinsaikou.source.CatalogueSource
import com.shinsaikou.source.ConfigurableSource
import com.shinsaikou.source.Source
import eu.kanade.tachiyomi.extension.model.InstallStep
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import tachiyomi.domain.extension.model.ExtensionStore
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/** Catalogs and extensions: what the app's `repo.*` and `ext.*` calls do. */
internal class Extensions(
    private val manager: ExtensionManager,
    private val stores: StoreFile,
    private val addStore: AddExtensionStore,
    private val updateStores: UpdateExtensionStores,
    private val packages: Packages,
    private val scope: CoroutineScope,
    private val progress: (ProgressBody) -> Unit,
) {
    private val jobs = AtomicLong(1)

    /** One install at a time: converting and loading keep every processor busy as it is. */
    private val installing = Mutex()
    private val running = ConcurrentHashMap<String, Job>()
    private val reading = Mutex()

    private suspend fun ready() = manager.isInitialized.first { it }

    // Catalogs

    suspend fun repos(): List<RepoBody> = stores.getAll().map { it.toBody() }

    suspend fun addRepo(url: String): RepoBody {
        val store = addStore.await(url).getOrThrow()
        manager.refreshStore(store.indexUrl).await()
        return store.toBody()
    }

    suspend fun removeRepo(url: String) {
        stores.remove(url)
        manager.forgetStore(url)
    }

    /** Reads every catalog again. Returns the ones that could not be read, by name. */
    suspend fun refresh(): List<String> {
        ready()
        updateStores.await()
        val failure = manager.refreshAvailable().exceptionOrNull() ?: return emptyList()
        if (failure !is RepoRefreshException) throw failure
        return failure.failures.map { (store, _) -> store.name.ifBlank { store.indexUrl } }
    }

    private fun ExtensionStore.toBody() = RepoBody(
        indexUrl = indexUrl,
        name = name,
        badgeLabel = badgeLabel,
        signingKeyFingerprint = signingKey,
        website = contact.website,
        discord = contact.discord,
        isLegacy = isLegacy,
    )

    // Offers

    /** Reads the catalogs the first time something needs to know what they offer. */
    private suspend fun offers(): List<Extension.Available> {
        ready()
        reading.withLock {
            if (manager.availableExtensions.value.isEmpty() && stores.getAll().isNotEmpty()) manager.refreshAvailable()
        }
        return manager.availableExtensions.value
    }

    suspend fun available(params: OfferParams): List<OfferBody> = offers()
        .filter { params.lang == null || it.lang == params.lang || it.lang == "all" }
        .filter { params.includeNsfw != false || !it.isNsfw }
        .map { offer ->
            OfferBody(
                pkgName = offer.packageName,
                name = offer.name,
                versionName = offer.versionName,
                versionCode = offer.versionCode,
                libVersion = offer.libVersion.toString(),
                lang = offer.lang,
                contentWarning = warning(offer.isNsfw),
                repoIndexUrl = offer.store.indexUrl,
                apkUrl = offer.apkUrl,
                jarUrl = offer.jarUrl,
                iconUrl = offer.iconUrl,
                sources = offer.sources.map { OfferedSourceBody(it.id.toString(), it.name, it.lang, it.homeUrl) },
            )
        }

    // Installed

    suspend fun installed(): List<InstalledBody> {
        ready()
        return manager.installedExtensions.value.map { it.toBody() } +
            manager.untrustedExtensions.value.map { it.toBody() } +
            manager.loadErrors.value.mapNotNull { it.toBody() }
    }

    suspend fun sources(): List<SourceBody> {
        ready()
        return manager.installedExtensions.value.flatMap { extension -> extension.sources.map { it.toBody(extension) } }
    }

    private fun Extension.Installed.toBody() = InstalledBody(
        pkgName = packageName,
        name = name,
        versionName = versionName,
        versionCode = versionCode,
        libVersion = libVersion.toString(),
        lang = lang,
        contentWarning = warning(isNsfw),
        repoIndexUrl = store?.indexUrl,
        signatureHash = fingerprint(extFile),
        isTrusted = true,
        hasUpdate = hasUpdate,
        isObsolete = isObsolete,
        iconPath = packages.icon(extFile)?.path,
        sources = sources.map { it.toBody(this) },
    )

    private fun fingerprint(file: File): String? =
        packages.record(file)?.signers?.lastOrNull()?.let { eu.kanade.tachiyomi.util.lang.Hash.sha256(it.hexToByteArray()) }

    private fun Extension.Untrusted.toBody() = InstalledBody(
        pkgName = packageName,
        name = name,
        versionName = versionName,
        versionCode = versionCode,
        libVersion = libVersion.toString(),
        lang = lang,
        contentWarning = warning(isNsfw),
        signatureHash = signatureHash,
        isTrusted = false,
        hasUpdate = packageName in manager.notLoadedUpdates.value,
    )

    /** One that would not load stays in the list without sources, so it can be updated or removed. */
    private fun LoadResult.Error.toBody(): InstalledBody? {
        val record = file?.let(packages::record)
        return InstalledBody(
            pkgName = packageName ?: return null,
            name = name ?: packageName!!,
            versionName = record?.versionName.orEmpty(),
            versionCode = versionCode ?: 0,
            libVersion = libVersion?.toString().orEmpty(),
            lang = "",
            contentWarning = warning(false),
            isTrusted = true,
            hasUpdate = packageName in manager.notLoadedUpdates.value,
            iconPath = file?.let { packages.icon(it)?.path },
            problem = listOfNotNull(reason, cause).joinToString(": "),
        )
    }

    private fun Source.toBody(extension: Extension.Installed) = SourceBody(
        id = id.toString(),
        name = name,
        lang = lang,
        pkgName = extension.packageName,
        // An extension may work its address out from its own settings, and fail at that.
        baseUrl = runCatching { baseUrl }.getOrNull(),
        supportsLatest = (this as? CatalogueSource)?.supportsLatest == true,
        isConfigurable = this is ConfigurableSource,
        contentWarning = warning(extension.isNsfw),
    )

    private fun warning(isNsfw: Boolean) = if (isNsfw) "NSFW" else "SAFE"

    suspend fun uninstall(packageName: String) {
        ready()
        if (packageName !in manager.packagesOnDisk()) throw CallFailure("NOT_INSTALLED", "The extension is not installed")
        manager.uninstall(packageName)
        packages.forget(packageName)
    }

    suspend fun trust(params: TrustParams): InstalledBody {
        ready()
        val extension = manager.untrustedExtensions.value.firstOrNull {
            it.packageName == params.pkgName && it.versionCode == params.versionCode && it.signatureHash == params.signatureHash
        } ?: throw CallFailure("NOT_INSTALLED", "The extension changed in the meantime. Look at it again.")
        manager.trust(extension)
        return loaded(params.pkgName)
    }

    /** The package as it is now, or why it did not load. */
    private fun loaded(packageName: String): InstalledBody {
        manager.installedExtensions.value.firstOrNull { it.packageName == packageName }?.let { return it.toBody() }
        manager.untrustedExtensions.value.firstOrNull { it.packageName == packageName }?.let { return it.toBody() }
        val error = manager.loadErrors.value.firstOrNull { it.packageName == packageName }
        throw error?.cause?.takeIf { it is ConversionException }
            ?: CallFailure("INVALID_EXTENSION", "The extension could not be loaded: ${error?.cause ?: error?.reason ?: "it is gone"}")
    }

    // Installing

    suspend fun install(params: InstallParams, updates: Boolean): JobBody {
        ready()
        val isInstalled = params.pkgName in manager.packagesOnDisk()
        if (updates && !isInstalled) throw CallFailure("NOT_INSTALLED", "The extension is not installed")
        val offer = offer(params) ?: throw CallFailure("NOT_FOUND", "No repository offers this extension")
        val id = "job-${jobs.getAndIncrement()}"
        val job = scope.launch {
            progress(ProgressBody(id, params.pkgName, "QUEUED"))
            val end = try {
                val installed = installNow(offer, params.forceApk) { phase -> progress(ProgressBody(id, params.pkgName, phase)) }
                ProgressBody(id, params.pkgName, "DONE", extension = installed)
            } catch (e: Throwable) {
                ProgressBody(id, params.pkgName, "FAILED", error = e.toBody())
            }
            progress(end)
        }
        running[params.pkgName] = job
        job.invokeOnCompletion { running.remove(params.pkgName, job) }
        return JobBody(id)
    }

    /** Stops the install or update of a package, also one still waiting for its turn. */
    suspend fun cancelInstall(packageName: String) {
        running[packageName]?.cancelAndJoin()
    }

    /** From the repository that was asked for, and no other. */
    private suspend fun offer(params: InstallParams): Extension.Available? {
        val all = offers()
        val from = params.repoIndexUrl?.let { manager.availableFrom(setOf(it)) } ?: all
        return from.firstOrNull { it.packageName == params.pkgName }
    }

    /** Installs [offer] and loads it. A catalog's jar needs no conversion, so it goes first. */
    suspend fun installNow(offer: Extension.Available, forceApk: Boolean = false, phase: (String) -> Unit = {}): InstalledBody =
        installing.withLock {
            val jar = offer.jarUrl.takeUnless { forceApk }
            val done = jar != null && download(offer, jar, phase) ||
                (jar == null || !manager.installFailures.value[offer.packageName].isFinal()) && download(offer, offer.apkUrl, phase)
            if (!done) {
                throw manager.installFailures.value[offer.packageName] ?: CallFailure("INTERNAL", "The install stopped")
            }
            loaded(offer.packageName)
        }

    /** A refusal the APK would get as well. */
    private fun Throwable?.isFinal(): Boolean =
        this is InstallFailedException && reason != com.shinsaikou.extensions.loader.InstallRejection.NOT_AN_EXTENSION

    private suspend fun download(offer: Extension.Available, url: String, phase: (String) -> Unit): Boolean = coroutineScope {
        val watching = launch {
            manager.installSteps.map { it[offer.packageName] }.distinctUntilChanged().collect { step ->
                when (step) {
                    InstallStep.Downloading -> phase("DOWNLOAD")
                    InstallStep.Installing -> phase("VERIFY")
                    InstallStep.Installed -> phase("LOAD")
                    else -> Unit
                }
            }
        }
        try {
            manager.installAndWait(offer.copy(apkUrl = url))
        } finally {
            watching.cancel()
        }
    }
}
