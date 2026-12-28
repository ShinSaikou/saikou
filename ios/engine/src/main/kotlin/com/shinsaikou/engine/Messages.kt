package com.shinsaikou.engine

import com.shinsaikou.source.model.ChapterInfo
import com.shinsaikou.source.model.MangaInfo
import com.shinsaikou.source.model.MangaStatus
import com.shinsaikou.source.model.UpdateStrategy
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

// The shapes that cross to the app, as `ios/SaikouRuntime/Messages.swift` reads them. A source's id
// needs all 64 bits, which not every JSON reader keeps, so it travels as text. Fields without a
// value are left out and every default is written.

internal val EngineJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
}

@Serializable
class EngineConfig(
    val dataDir: String,
    val cacheDir: String,
    val tmpDir: String,
    val appVersion: String = "0.0.0",
    val userAgent: String = SAFARI,
) {
    companion object {
        /** What the requests go out as unless a source has a name of its own: they are an iPhone's. */
        const val SAFARI = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 " +
            "(KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    }
}

@Serializable
internal class Call(val id: String = "", val method: String, val params: JsonObject = JsonObject(emptyMap()))

@Serializable
internal class Reply(val id: String, val result: JsonElement? = null, val error: ErrorBody? = null)

@Serializable
internal class ErrorBody(
    val code: String,
    val message: String,
    val retryable: Boolean = false,
    val httpStatus: Int? = null,
    val url: String? = null,
    val sourceId: String? = null,
    val stack: String? = null,
)

@Serializable
internal class Event<T>(val event: String, val data: T)

@Serializable
internal class ToastBody(val text: String, val long: Boolean)

@Serializable
internal class Empty

@Serializable
internal class HelloBody(
    val protocolVersion: Int,
    val hostVersion: String,
    val libVersionMin: Double,
    val libVersionMax: Double,
    val jvm: String,
    val capabilities: List<String>,
    val engines: Map<String, String>,
)

@Serializable
internal class InitParams(val userAgent: String? = null)

@Serializable
internal class RepoBody(
    val indexUrl: String,
    val name: String,
    val badgeLabel: String,
    val signingKeyFingerprint: String,
    val website: String,
    val discord: String?,
    val isLegacy: Boolean,
    val enabled: Boolean = true,
)

@Serializable
internal class UrlParams(val url: String)

@Serializable
internal class RefreshBody(val failedRepos: List<String>)

@Serializable
internal class OfferedSourceBody(val id: String, val name: String, val lang: String, val homeUrl: String)

@Serializable
internal class OfferBody(
    val pkgName: String,
    val name: String,
    val versionName: String,
    val versionCode: Long,
    val libVersion: String,
    val lang: String,
    val contentWarning: String,
    val repoIndexUrl: String,
    val apkUrl: String,
    val jarUrl: String?,
    val iconUrl: String,
    val sources: List<OfferedSourceBody>,
)

@Serializable
internal class SourceBody(
    val id: String,
    val name: String,
    val lang: String,
    val pkgName: String,
    val baseUrl: String?,
    val supportsLatest: Boolean,
    val isConfigurable: Boolean,
    val contentWarning: String,
)

@Serializable
internal class InstalledBody(
    val pkgName: String,
    val name: String,
    val versionName: String,
    val versionCode: Long,
    val libVersion: String,
    val lang: String,
    val contentWarning: String,
    val repoIndexUrl: String? = null,
    val signatureHash: String? = null,
    val isTrusted: Boolean,
    val hasUpdate: Boolean = false,
    val isObsolete: Boolean = false,
    val iconPath: String? = null,
    /** Why it has no sources, when it would not load. */
    val problem: String? = null,
    val sources: List<SourceBody> = emptyList(),
)

@Serializable
internal class OfferParams(val lang: String? = null, val includeNsfw: Boolean? = null)

@Serializable
internal class InstallParams(val pkgName: String, val repoIndexUrl: String? = null, val forceApk: Boolean = false)

@Serializable
internal class PackageParams(val pkgName: String)

@Serializable
internal class TrustParams(val pkgName: String, val versionCode: Long, val signatureHash: String)

@Serializable
internal class JobBody(val jobId: String)

@Serializable
internal class ProgressBody(
    val jobId: String,
    val pkgName: String,
    val phase: String,
    val error: ErrorBody? = null,
    val extension: InstalledBody? = null,
)

@Serializable
internal class MangaBody(
    val url: String,
    val title: String,
    val artist: String? = null,
    val author: String? = null,
    val description: String? = null,
    val genre: String? = null,
    val status: Int = 0,
    val thumbnailUrl: String? = null,
    val updateStrategy: String = "ALWAYS_UPDATE",
    val initialized: Boolean = false,
    val memo: JsonObject = MangaInfo.EMPTY_MEMO,
) {
    constructor(manga: MangaInfo) : this(
        url = manga.url,
        title = manga.title,
        artist = manga.artist,
        author = manga.author,
        description = manga.description,
        genre = manga.genre,
        status = manga.status.code,
        thumbnailUrl = manga.thumbnailUrl,
        updateStrategy = manga.updateStrategy.name,
        initialized = manga.initialized,
        memo = manga.memo,
    )

    fun toManga() = MangaInfo(
        url = url,
        title = title,
        thumbnailUrl = thumbnailUrl,
        artist = artist,
        author = author,
        status = MangaStatus.fromCode(status),
        description = description,
        genre = genre,
        updateStrategy = UpdateStrategy.entries.firstOrNull { it.name == updateStrategy } ?: UpdateStrategy.ALWAYS_UPDATE,
        initialized = initialized,
        memo = memo,
    )
}

@Serializable
internal class ChapterBody(
    val url: String,
    val name: String,
    val dateUpload: Long = 0,
    val chapterNumber: Double = -1.0,
    val scanlator: String? = null,
    val memo: JsonObject = MangaInfo.EMPTY_MEMO,
) {
    constructor(chapter: ChapterInfo) : this(
        url = chapter.url,
        name = chapter.name,
        dateUpload = chapter.dateUpload,
        // Through its text, so 10.1 stays 10.1 and doesn't become 10.100000381469727.
        chapterNumber = chapter.chapterNumber.toString().toDouble().takeIf { it.isFinite() } ?: -1.0,
        scanlator = chapter.scanlator,
        memo = chapter.memo,
    )

    fun toChapter() = ChapterInfo(
        url = url,
        name = name,
        chapterNumber = chapterNumber.toFloat(),
        scanlator = scanlator,
        dateUpload = dateUpload,
        memo = memo,
    )
}

@Serializable
internal class PageBody(val index: Int, val url: String = "", val imageUrl: String? = null)

@Serializable
internal class ListingBody(val mangas: List<MangaBody>, val hasNextPage: Boolean)

@Serializable
internal class UpdateBody(val manga: MangaBody, val chapters: List<ChapterBody>)

@Serializable
internal class ImageBody(val path: String, val mimeType: String?, val size: Long)

@Serializable
internal class SourceParams(val sourceId: String)

@Serializable
internal class ListingParams(val sourceId: String, val page: Int = 1)

@Serializable
internal class SearchParams(
    val sourceId: String,
    val page: Int = 1,
    val query: String = "",
    val filters: List<FilterBody>? = null,
)

@Serializable
internal class UpdateParams(
    val sourceId: String,
    val manga: MangaBody,
    val chapters: List<ChapterBody> = emptyList(),
    val fetchDetails: Boolean = true,
    val fetchChapters: Boolean = true,
)

@Serializable
internal class PagesParams(val sourceId: String, val chapter: ChapterBody)

@Serializable
internal class ImageParams(val sourceId: String, val page: PageBody)

@Serializable
internal class TitleParams(val sourceId: String, val manga: MangaBody)

@Serializable
internal class CoverParams(val sourceId: String, val url: String)

@Serializable
internal class PreferenceBody(
    val type: String,
    val key: String?,
    val title: String?,
    val summary: String?,
    val visible: Boolean,
    val enabled: Boolean,
    val entries: List<String>? = null,
    val entryValues: List<String>? = null,
    val value: JsonElement? = null,
    val default: JsonElement? = null,
    val text: String? = null,
)

@Serializable
internal class PreferenceParams(val sourceId: String, val index: Int, val key: String? = null, val value: JsonElement)

@Serializable
internal class SettingsParams(val settings: Map<String, JsonObject>)

@Serializable
internal class PreferenceResult(val accepted: Boolean, val preferences: List<PreferenceBody>)

@Serializable
internal class CookieParams(val url: String, val cookies: List<CookieStore.Saved>)

@Serializable
internal class CountBody(val imported: Int)

@Serializable
internal class CancelParams(val id: String)
