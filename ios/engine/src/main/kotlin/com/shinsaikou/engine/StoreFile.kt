package com.shinsaikou.engine

import com.shinsaikou.domain.extension.ExtensionStoreDuplicates
import com.shinsaikou.domain.extension.repository.ExtensionStoreRepository
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.serialization.Serializable
import tachiyomi.domain.extension.model.ExtensionStore
import java.io.File

/** The catalogs, in a file where Android has a database table. */
internal class StoreFile(private val file: StoredFile) : ExtensionStoreRepository {
    constructor(file: File) : this(StoredFile(file))

    @Serializable
    private class Row(
        val indexUrl: String,
        val name: String,
        val badgeLabel: String,
        val signingKey: String,
        val website: String,
        val discord: String?,
        val isLegacy: Boolean,
        val extensionListUrl: String?,
    )

    private val rows = MutableStateFlow(
        file.read()?.let { runCatching { EngineJson.decodeFromString<List<Row>>(it) }.getOrNull() }.orEmpty().map {
            ExtensionStore(
                it.indexUrl, it.name, it.badgeLabel, it.signingKey,
                ExtensionStore.Contact(it.website, it.discord), it.isLegacy, it.extensionListUrl,
            )
        },
    )

    /** As [StoredFile.flush]. */
    fun flush(): Boolean = file.flush()

    /** Runs [change] on the rows as they are, and saves them when they became others. */
    @Synchronized
    private fun <T> edit(change: (MutableList<ExtensionStore>) -> T): T {
        val next = rows.value.toMutableList()
        val result = change(next)
        if (next == rows.value) return result
        rows.value = next
        file.write {
            EngineJson.encodeToString(
                rows.value.map {
                    Row(
                        it.indexUrl, it.name, it.badgeLabel, it.signingKey,
                        it.contact.website, it.contact.discord, it.isLegacy, it.extensionListUrl,
                    )
                },
            )
        }
        return result
    }

    override suspend fun get(indexUrl: String): ExtensionStore? = rows.value.firstOrNull { it.indexUrl == indexUrl }

    override suspend fun getAll(): List<ExtensionStore> = rows.value

    override fun getAllAsFlow(): Flow<List<ExtensionStore>> = rows

    override fun getCountAsFlow(): Flow<Long> = rows.map { it.size.toLong() }

    override suspend fun upsert(store: ExtensionStore) = put(store)

    fun put(store: ExtensionStore) = edit { rows ->
        val at = rows.indexOfFirst { it.indexUrl == store.indexUrl }
        if (at < 0) rows += store else rows[at] = store
    }

    override suspend fun updateIfSigningKey(store: ExtensionStore, expectedSigningKey: String): Boolean = edit { rows ->
        val at = rows.indexOfFirst { it.indexUrl == store.indexUrl && it.signingKey == expectedSigningKey }
        if (at >= 0) rows[at] = store
        at >= 0
    }

    override suspend fun remove(indexUrl: String) {
        edit { rows -> rows.removeAll { it.indexUrl == indexUrl } }
    }

    override suspend fun mergeDuplicates(): Int = edit { rows ->
        val merge = ExtensionStoreDuplicates.merge(rows)
        merge.updated.forEach { store -> rows[rows.indexOfFirst { it.indexUrl == store.indexUrl }] = store }
        rows.removeAll { it.indexUrl in merge.removed }
        merge.removed.size
    }
}
