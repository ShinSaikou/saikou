package com.shinsaikou.engine

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import tachiyomi.domain.extension.model.ExtensionStore
import java.io.File

class StoreFileTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private val file get() = StoredFile(File(folder, "repos.json"))

    private fun catalog(url: String, name: String = "Name", key: String = "key") =
        ExtensionStore(url, name, "B", key, ExtensionStore.Contact("https://example.com", "chat"), true, "https://example.com/list")

    private val one = "https://example.com/one/index.pb"
    private val two = "https://example.com/two/index.pb"

    @Test
    fun everyFieldSurvivesARestart() = runBlocking<Unit> {
        val written = file
        val first = StoreFile(written)
        first.upsert(catalog(one))
        first.upsert(catalog(two, key = ""))
        written.flush()
        assertEquals(listOf(catalog(one), catalog(two, key = "")), StoreFile(file).getAll())
    }

    @Test
    fun upsertReplacesByAddressAndRemoveTakesOne() = runBlocking<Unit> {
        val written = file
        val stores = StoreFile(written)
        stores.upsert(catalog(one))
        stores.upsert(catalog(two))
        stores.upsert(catalog(one, name = "New"))
        assertEquals(listOf("New", "Name"), stores.getAll().map { it.name })
        assertEquals(2L, stores.getCountAsFlow().first())
        stores.remove(one)
        stores.remove("https://example.com/none")
        assertNull(stores.get(one))
        written.flush()
        assertEquals(listOf(two), StoreFile(file).getAll().map { it.indexUrl })
    }

    @Test
    fun anUpdateOnlyGoesThroughWithTheExpectedKey() = runBlocking<Unit> {
        val stores = StoreFile(file)
        stores.upsert(catalog(one))
        assertEquals(false, stores.updateIfSigningKey(catalog(one, name = "Other", key = "new"), "wrong"))
        assertEquals("Name", stores.get(one)!!.name)
        assertEquals(false, stores.updateIfSigningKey(catalog(two), "key"))
        assertEquals(true, stores.updateIfSigningKey(catalog(one, name = "Other"), "key"))
        assertEquals("Other", stores.get(one)!!.name)
    }

    @Test
    fun twoAddressesOfOneCatalogBecomeOne() = runBlocking<Unit> {
        val stores = StoreFile(file)
        stores.upsert(catalog("https://example.com/one/repo.json", name = ""))
        stores.upsert(catalog(one))
        stores.upsert(catalog(two))
        assertEquals(1, stores.mergeDuplicates())
        assertEquals(listOf(one, two), stores.getAll().map { it.indexUrl })
        assertEquals(0, stores.mergeDuplicates())
    }

    @Test
    fun aDamagedOrMissingFileIsAnEmptyList() = runBlocking<Unit> {
        assertEquals(emptyList<ExtensionStore>(), StoreFile(file).getAll())
        File(folder, "repos.json").writeText("[{\"indexUrl\":")
        val written = file
        val stores = StoreFile(written)
        assertEquals(emptyList<ExtensionStore>(), stores.getAll())
        stores.upsert(catalog(one))
        written.flush()
        assertEquals(1, StoreFile(file).getAll().size)
    }
}
