package com.shinsaikou.engine

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.AssetManager
import android.content.res.Resources
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** The app as extensions see it: its folders, its settings files and a package manager. */
internal class PhoneApplication(
    private val home: File,
    private val caches: File,
    private val packages: PackageManager,
) : Application() {
    private val documents = File(home, "files")
    private val settings = ConcurrentHashMap<String, StoredPreferences>()
    private val ownResources by lazy { Resources(AssetManager(classLoader)) }
    private val info = ApplicationInfo().apply {
        packageName = PACKAGE
        processName = PACKAGE
        dataDir = home.path
        targetSdkVersion = 36
        nonLocalizedLabel = "Saikou"
    }

    init {
        documents.mkdirs()
        caches.mkdirs()
    }

    private fun settingsFile(name: String) = File(home, "settings/${name.replace('/', '_')}.json")

    override fun getApplicationInfo(): ApplicationInfo = info
    override fun getPackageManager(): PackageManager = packages
    override fun getPackageName(): String = PACKAGE
    override fun getClassLoader(): ClassLoader = PhoneApplication::class.java.classLoader
    override fun getResources(): Resources = ownResources
    override fun getAssets(): AssetManager = ownResources.assets
    override fun getDataDir(): File = home
    override fun getFilesDir(): File = documents
    override fun getCacheDir(): File = caches

    override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences =
        settings.computeIfAbsent(name ?: "null") { StoredPreferences(settingsFile(it)) }

    /** As [StoredFile.flush], for every file of settings. */
    fun flushSettings(): Boolean = settings.values.map { it.flush() }.all { it }

    override fun deleteSharedPreferences(name: String): Boolean {
        settings[name]?.edit()?.clear()?.commit()
        return settingsFile(name).delete()
    }

    override fun getSystemServiceName(serviceClass: Class<*>): String? =
        if (serviceClass == ActivityManager::class.java) ACTIVITY_SERVICE else null

    override fun getSystemService(name: String): Any? = if (name == ACTIVITY_SERVICE) ActivityManager() else null

    override fun startActivity(intent: Intent) {
        throw android.content.ActivityNotFoundException("No activity can be started from an extension")
    }

    companion object {
        const val PACKAGE = "com.shinsaikou"
    }
}
