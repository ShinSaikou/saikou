package com.shinsaikou.engine

import android.content.SharedPreferences
import android.content.SharedPreferences.Editor
import android.content.SharedPreferences.OnSharedPreferenceChangeListener
import android.os.Handler
import android.os.Looper
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.util.WeakHashMap

/**
 * One file of settings. Values keep their type; asking for another type converts when that can be
 * done, because settings brought over from the engine this one replaced are all text.
 */
internal class StoredPreferences(private val file: StoredFile) : SharedPreferences {
    constructor(file: File) : this(StoredFile(file))

    private val values = LinkedHashMap<String, Any>()

    /** Weak, as Android's are: a source that forgot to unregister must not be kept for good. */
    private val listeners = WeakHashMap<OnSharedPreferenceChangeListener, Unit>()

    init {
        val saved = file.read()?.let { runCatching { EngineJson.parseToJsonElement(it).jsonObject }.getOrNull() }
        saved?.forEach { (key, value) -> value.toValue()?.let { values[key] = it } }
    }

    private fun JsonElement.toValue(): Any? = when (this) {
        is JsonArray -> mapTo(LinkedHashSet()) { it.jsonPrimitive.content }
        is JsonObject -> entries.firstOrNull()?.let { (type, number) ->
            val text = number.jsonPrimitive.content
            when (type) {
                "int" -> text.toIntOrNull()
                "long" -> text.toLongOrNull()
                "float" -> text.toFloatOrNull()
                else -> null
            }
        }
        is JsonPrimitive -> if (isString) content else content.toBooleanStrictOrNull()
    }

    private fun Any.toJson(): JsonElement = when (this) {
        is Boolean -> JsonPrimitive(this)
        is Int -> JsonObject(mapOf("int" to JsonPrimitive(this)))
        is Long -> JsonObject(mapOf("long" to JsonPrimitive(this)))
        is Float -> JsonObject(mapOf("float" to JsonPrimitive(toString())))
        is Set<*> -> JsonArray(map { JsonPrimitive(it.toString()) })
        else -> JsonPrimitive(toString())
    }

    fun toJson(): JsonObject {
        val copy = synchronized(values) { LinkedHashMap(values) }
        return buildJsonObject { copy.forEach { (key, value) -> put(key, value.toJson()) } }
    }

    /** Takes over what [saved] holds, as [toJson] wrote it. */
    fun restore(saved: JsonObject) {
        val added = saved.mapNotNull { (key, value) -> value.toValue()?.let { key to it } }.toMap()
        synchronized(values) { values.putAll(added) }
        save()
        announce(added.keys)
    }

    private fun save() = file.write { EngineJson.encodeToString(toJson()) }

    private operator fun get(key: String?): Any? = synchronized(values) { values[key] }

    override fun getAll(): Map<String, *> = synchronized(values) { LinkedHashMap(values) }

    override fun getString(key: String?, defValue: String?): String? = when (val value = this[key]) {
        null, is Set<*> -> defValue
        else -> value.toString()
    }

    override fun getStringSet(key: String?, defValues: Set<String>?): Set<String>? {
        val value = this[key] as? Set<*> ?: return defValues
        return value.mapTo(LinkedHashSet()) { it.toString() }
    }

    override fun getInt(key: String?, defValue: Int): Int = when (val value = this[key]) {
        is Number -> value.toInt()
        is String -> value.toIntOrNull() ?: defValue
        else -> defValue
    }

    override fun getLong(key: String?, defValue: Long): Long = when (val value = this[key]) {
        is Number -> value.toLong()
        is String -> value.toLongOrNull() ?: defValue
        else -> defValue
    }

    override fun getFloat(key: String?, defValue: Float): Float = when (val value = this[key]) {
        is Number -> value.toFloat()
        is String -> value.toFloatOrNull() ?: defValue
        else -> defValue
    }

    override fun getBoolean(key: String?, defValue: Boolean): Boolean = when (val value = this[key]) {
        is Boolean -> value
        is String -> value.toBooleanStrictOrNull() ?: defValue
        else -> defValue
    }

    override fun contains(key: String?): Boolean = this[key] != null

    override fun registerOnSharedPreferenceChangeListener(listener: OnSharedPreferenceChangeListener) {
        synchronized(listeners) { listeners[listener] = Unit }
    }

    override fun unregisterOnSharedPreferenceChangeListener(listener: OnSharedPreferenceChangeListener) {
        synchronized(listeners) { listeners.remove(listener) }
    }

    /** As [StoredFile.flush]. */
    fun flush(): Boolean = file.flush()

    override fun edit(): Editor = object : Editor {
        private val changes = LinkedHashMap<String, Any?>()
        private var clears = false

        private fun change(key: String, value: Any?): Editor = apply { synchronized(changes) { changes[key] = value } }

        override fun putString(key: String, value: String?) = change(key, value)
        override fun putStringSet(key: String, values: Set<String>?) = change(key, values?.let(::LinkedHashSet))
        override fun putInt(key: String, value: Int) = change(key, value)
        override fun putLong(key: String, value: Long) = change(key, value)
        override fun putFloat(key: String, value: Float) = change(key, value)
        override fun putBoolean(key: String, value: Boolean) = change(key, value)
        override fun remove(key: String) = change(key, null)
        override fun clear(): Editor = apply { clears = true }

        override fun commit(): Boolean {
            apply()
            return flush()
        }

        override fun apply() {
            val changed = LinkedHashSet<String>()
            synchronized(values) {
                if (clears) {
                    changed += values.keys
                    values.clear()
                }
                synchronized(changes) {
                    changes.forEach { (key, value) ->
                        val before = if (value == null) values.remove(key) else values.put(key, value)
                        if (before != value) changed += key
                    }
                    changes.clear()
                }
                clears = false
            }
            if (changed.isEmpty()) return
            save()
            announce(changed)
        }
    }

    private fun announce(keys: Set<String>) {
        val told = synchronized(listeners) { listeners.keys.toList() }
        if (told.isEmpty()) return
        val tell = Runnable { keys.forEach { key -> told.forEach { it.onSharedPreferenceChanged(this, key) } } }
        if (Looper.getMainLooper().isCurrentThread) tell.run() else Handler(Looper.getMainLooper()).post(tell)
    }
}
