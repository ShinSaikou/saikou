// Fresh: tests the modified SetMangaCategories, which lives in this package
package tachiyomi.domain.category.interactor

import io.kotest.matchers.shouldBe
import io.mockk.coEvery
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import tachiyomi.domain.manga.repository.MangaRepository

class SetMangaCategoriesTest {

    private val mangaRepository = mockk<MangaRepository>()
    private val setMangaCategories = SetMangaCategories(mangaRepository)

    @Test
    fun `await says whether the write went through`() = runTest {
        coEvery { mangaRepository.setMangaCategories(1L, any()) } returns Unit
        coEvery { mangaRepository.setMangaCategories(2L, any()) } throws IllegalStateException("no such category")

        setMangaCategories.await(1L, listOf(5L)) shouldBe true
        setMangaCategories.await(2L, listOf(5L)) shouldBe false
    }
}
