package com.shinsaikou.engine

import android.content.Context
import android.widget.EditText
import androidx.preference.CheckBoxPreference
import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceGroup
import androidx.preference.PreferenceManager
import androidx.preference.PreferenceScreen
import androidx.preference.TwoStatePreference
import com.shinsaikou.extensions.ExtensionManager
import com.shinsaikou.extensions.di.SourcePreferencesFiles
import com.shinsaikou.source.CatalogueSource
import com.shinsaikou.source.ConfigurableSource
import com.shinsaikou.source.Source
import com.shinsaikou.source.model.FilterList
import com.shinsaikou.source.model.ImageResult
import com.shinsaikou.source.model.MangaPage
import com.shinsaikou.source.model.PageInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import okio.buffer
import okio.sink
import java.io.File
import java.util.UUID

/** What the app's `source.*` calls do. */
internal class Sources(
    private val manager: ExtensionManager,
    private val context: Context,
    private val images: File,
) {
    private suspend fun source(id: String): Source {
        manager.isInitialized.first { it }
        return manager.sources.value.firstOrNull { it.id.toString() == id }
            ?: throw CallFailure("SOURCE_NOT_FOUND", "The source is not installed")
    }

    private suspend fun catalogue(id: String): CatalogueSource = source(id) as? CatalogueSource
        ?: throw CallFailure("SOURCE_NOT_FOUND", "The source can't be browsed")

    private fun MangaPage.toBody() = ListingBody(mangas.map(::MangaBody), hasNextPage)

    suspend fun popular(params: ListingParams) = catalogue(params.sourceId).getPopularManga(params.page).toBody()

    suspend fun latest(params: ListingParams) = catalogue(params.sourceId).getLatestUpdates(params.page).toBody()

    suspend fun search(params: SearchParams): ListingBody {
        val source = catalogue(params.sourceId)
        val filters = if (params.filters == null) FilterList.EMPTY else source.getFilterList().withStates(params.filters)
        return source.getSearchManga(params.page, params.query, filters).toBody()
    }

    suspend fun filters(params: SourceParams): List<FilterBody> {
        val source = catalogue(params.sourceId)
        return withContext(Dispatchers.IO) { source.getFilterList().map { it.toBody() } }
    }

    suspend fun update(params: UpdateParams): UpdateBody {
        val chapters = params.chapters.map { it.toChapter() }
        val update = source(params.sourceId)
            .getMangaUpdate(params.manga.toManga(), chapters, params.fetchDetails, params.fetchChapters)
        return UpdateBody(
            manga = update.manga?.let(::MangaBody) ?: params.manga,
            chapters = update.chapters?.map(::ChapterBody) ?: params.chapters,
        )
    }

    /** The title's page on the source's website, or the front page of a source that has no such page. */
    suspend fun address(params: TitleParams): String {
        val source = source(params.sourceId)
        val page = withContext(Dispatchers.IO) { runCatching { source.getMangaUrl(params.manga.toManga()) }.getOrNull() }
        return page ?: source.homeUrl ?: throw CallFailure("SOURCE_NOT_FOUND", "The source has no website")
    }

    /** The chapter's page on the source's website. */
    suspend fun address(params: PagesParams): String {
        val source = source(params.sourceId)
        return withContext(Dispatchers.IO) { runCatching { source.getChapterUrl(params.chapter.toChapter()) }.getOrNull() }
            ?: throw CallFailure("SOURCE_NOT_FOUND", "The source has no page for the chapter")
    }

    suspend fun pages(params: PagesParams): List<PageBody> =
        source(params.sourceId).getPageList(params.chapter.toChapter()).map { PageBody(it.index, it.url, it.imageUrl) }

    suspend fun image(params: ImageParams): ImageBody {
        val page = params.page
        return save(source(params.sourceId).getImage(PageInfo(page.index, page.url, page.imageUrl)))
    }

    suspend fun cover(params: CoverParams): ImageBody = save(
        source(params.sourceId).getCoverImage(params.url)
            ?: throw CallFailure("SOURCE_NOT_FOUND", "The source has no covers of its own"),
    )

    /** Puts the image in a file of its own, which the app takes away. */
    private suspend fun save(image: ImageResult): ImageBody = image.use {
        runInterruptible(Dispatchers.IO) {
            images.mkdirs()
            val file = File(images, UUID.randomUUID().toString())
            try {
                val size = file.sink().buffer().use { it.writeAll(image.source()) }
                if (size == 0L) throw CallFailure("SOURCE_EXCEPTION", "The site sent an empty image", retryable = true)
                ImageBody(file.path, imageType(file) ?: image.contentType, size)
            } catch (e: Throwable) {
                file.delete()
                throw e
            }
        }
    }

    // Settings

    /** The source's own settings, set up anew each time: a source may draw them from what is stored. */
    private suspend fun screen(id: String): PreferenceScreen {
        val source = source(id) as? ConfigurableSource
            ?: throw CallFailure("SOURCE_NOT_FOUND", "The source has no settings")
        return withContext(Dispatchers.Main) {
            val manager = PreferenceManager(context)
            manager.setSharedPreferencesName(SourcePreferencesFiles.fileName(source.id))
            manager.createPreferenceScreen(context).also(source::setupPreferenceScreen)
        }
    }

    /** Every row in order, the ones inside a group after its title. */
    private fun PreferenceGroup.rows(): List<Preference> = (0 until preferenceCount).flatMap { index ->
        val row = getPreference(index)
        if (row is PreferenceGroup) listOf(row) + row.rows() else listOf(row)
    }

    suspend fun preferences(params: SourceParams): List<PreferenceBody> {
        val screen = screen(params.sourceId)
        return withContext(Dispatchers.Main) { screen.rows().map { it.toBody() } }
    }

    suspend fun setPreference(params: PreferenceParams): PreferenceResult {
        val screen = screen(params.sourceId)
        val accepted = withContext(Dispatchers.Main) {
            val row = screen.rows().getOrNull(params.index)?.takeIf { it.key == params.key }
                ?: throw CallFailure("INVALID_PARAMS", "The source has changed its settings. Open them again.")
            row.change(params.value)
        }
        (SourcePreferencesFiles.forSource(context, params.sourceId.toLong()) as? StoredPreferences)?.flush()
        return PreferenceResult(accepted, preferences(SourceParams(params.sourceId)))
    }

    /** What each installed source stores, by the source's id, for a backup. */
    suspend fun settings(): Map<String, JsonObject> = withContext(Dispatchers.IO) {
        manager.isInitialized.first { it }
        manager.sources.value.filterIsInstance<ConfigurableSource>().mapNotNull { source ->
            val stored = SourcePreferencesFiles.forSource(context, source.id) as? StoredPreferences
            stored?.toJson()?.takeIf { it.isNotEmpty() }?.let { source.id.toString() to it }
        }.toMap()
    }

    /**
     * Stores the settings of a backup over the ones here, also those of sources that aren't installed
     * yet. Returns for how many sources.
     */
    suspend fun restoreSettings(settings: Map<String, JsonObject>): Int = withContext(Dispatchers.IO) {
        settings.count { (id, values) ->
            val stored = SourcePreferencesFiles.forSource(context, id.toLongOrNull() ?: return@count false) as? StoredPreferences
            stored?.restore(values)
            stored?.flush() == true
        }
    }

    /** Asks the source whether it takes [value], and stores it when it does. */
    private fun Preference.change(value: JsonElement): Boolean {
        fun wrong(): Nothing = throw CallFailure("INVALID_PARAMS", "That is no value for this setting")
        val text = (value as? JsonPrimitive)?.takeIf { it.isString }?.content
        return when (this) {
            is TwoStatePreference -> {
                val on = (value as? JsonPrimitive)?.booleanOrNull ?: wrong()
                callChangeListener(on).also { if (it) isChecked = on }
            }
            is EditTextPreference -> {
                val typed = text ?: wrong()
                (fits(typed) && callChangeListener(typed)).also { if (it) this.text = typed }
            }
            is ListPreference -> {
                val chosen = text ?: wrong()
                if (findIndexOfValue(chosen) < 0) wrong()
                callChangeListener(chosen).also { if (it) this.value = chosen }
            }
            is MultiSelectListPreference -> {
                val chosen = (value as? JsonArray)?.mapTo(LinkedHashSet()) { (it as JsonPrimitive).content } ?: wrong()
                callChangeListener(chosen).also { if (it) values = chosen }
            }
            else -> wrong()
        }
    }

    /**
     * A source checks what is typed by watching the text field: on Android a mark on the field keeps
     * the dialog's OK button off. The field here is never shown, and still tells.
     */
    private fun EditTextPreference.fits(typed: String): Boolean {
        val listener = onBindEditTextListener ?: return true
        return try {
            val field = EditText(context)
            field.setText(text.orEmpty())
            listener.onBindEditText(field)
            field.setText(typed)
            field.error == null
        } catch (e: Exception) {
            android.util.Log.w("Sources", "A source's check of its own setting failed", e)
            true
        }
    }

    private fun Preference.toBody(): PreferenceBody {
        fun Array<out CharSequence>?.texts() = this?.map { it.toString() }
        fun Set<*>.toJson() = JsonArray(map { JsonPrimitive(it.toString()) })
        val default = defaultValue
        return PreferenceBody(
            type = when (this) {
                is CheckBoxPreference -> "checkBox"
                is TwoStatePreference -> "switch"
                is EditTextPreference -> "editText"
                is ListPreference -> "list"
                is MultiSelectListPreference -> "multiSelectList"
                else -> "text"
            },
            key = key,
            title = title?.toString(),
            summary = when (this) {
                is TwoStatePreference -> (if (isChecked) summaryOn else summaryOff) ?: summary
                else -> summary
            }?.toString(),
            visible = isVisible,
            enabled = isEnabled,
            entries = when (this) {
                is ListPreference -> entries.texts()
                is MultiSelectListPreference -> entries.texts()
                else -> null
            },
            entryValues = when (this) {
                is ListPreference -> entryValues.texts()
                is MultiSelectListPreference -> entryValues.texts()
                else -> null
            },
            value = when (this) {
                is TwoStatePreference -> JsonPrimitive(isChecked)
                is EditTextPreference -> text?.let(::JsonPrimitive)
                is ListPreference -> value?.let(::JsonPrimitive)
                is MultiSelectListPreference -> values.toJson()
                else -> null
            },
            default = when (default) {
                null -> null
                is Boolean -> JsonPrimitive(default)
                is Set<*> -> default.toJson()
                else -> JsonPrimitive(default.toString())
            },
            text = (this as? EditTextPreference)?.text,
        )
    }
}

/** The kind of image by its first bytes: a site's own word for it is wrong too often. */
internal fun imageType(file: File): String? {
    val head = file.inputStream().use { it.readNBytes(16) }
    fun at(offset: Int, text: String) =
        head.size >= offset + text.length && text.indices.all { head[offset + it].toInt() and 0xff == text[it].code }
    return when {
        at(0, "\u00ff\u00d8\u00ff") -> "image/jpeg"
        at(0, "\u0089PNG") -> "image/png"
        at(0, "GIF8") -> "image/gif"
        at(0, "RIFF") && at(8, "WEBP") -> "image/webp"
        at(4, "ftypavif") || at(4, "ftypavis") -> "image/avif"
        at(4, "ftyphei") || at(4, "ftypmif1") -> "image/heic"
        at(0, "\u00ff\u000a") || at(4, "JXL ") -> "image/jxl"
        else -> null
    }
}
