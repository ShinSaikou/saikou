// Vendored from upstream v0.20.4: domain/src/main/java/tachiyomi/domain/category/interactor/SetMangaCategories.kt (modified: yes)
package tachiyomi.domain.category.interactor

import logcat.LogPriority
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.manga.repository.MangaRepository

/** Modified: [await] says whether the write went through, so a screen can tell the owner it did not. */
class SetMangaCategories(
    private val mangaRepository: MangaRepository,
) {

    suspend fun await(mangaId: Long, categoryIds: List<Long>): Boolean {
        return try {
            mangaRepository.setMangaCategories(mangaId, categoryIds)
            true
        } catch (e: Exception) {
            logcat(LogPriority.ERROR, e)
            false
        }
    }
}
