package com.shinsaikou.engine

import android.content.pm.PackageManager
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

class PackagesTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private val index get() = File(folder, "packages.json")
    private val code get() = File(folder, "code")
    private val icons get() = File(folder, "icons")

    private fun packages() = Packages("2.0", StoredFile(index), code, icons)

    private val text = """
        <manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.example.reader"
            android:versionCode="12" android:versionName="1.4.12">
          <uses-feature android:name="tachiyomi.extension"/>
          <application android:label="Example">
            <meta-data android:name="tachiyomi.extension.class" android:value="123"/>
            <meta-data android:name="count" android:value="3"/>
            <meta-data android:name="ratio" android:value="0.5"/>
            <meta-data android:name="on" android:value="true"/>
            <meta-data android:name="words" android:value="some words"/>
            <meta-data android:name="from" android:value="@string/x"/>
          </application>
        </manifest>
    """.trimIndent()

    private fun jar(name: String = "com.example.reader.ext", manifest: ByteArray = text.toByteArray(), vararg more: Pair<String, ByteArray>) =
        zip(File(folder, name), "AndroidManifest.xml" to manifest, *more)

    @Test
    fun aTextManifestIsReadWithItsTypes() {
        val info = packages().getPackageArchiveInfo(jar().path, 0)!!
        assertEquals("com.example.reader", info.packageName)
        assertEquals("1.4.12", info.versionName)
        assertEquals(12, info.versionCode)
        assertEquals(listOf("tachiyomi.extension"), info.reqFeatures.map { it.name })
        assertEquals("Example", info.applicationInfo.nonLocalizedLabel)
        val meta = info.applicationInfo.metaData
        // A class name stays a name though it looks like a number.
        assertEquals("123", meta.getString("tachiyomi.extension.class"))
        assertEquals(3, meta.getInt("count"))
        assertEquals(0.5f, meta.getFloat("ratio"))
        assertEquals(true, meta.getBoolean("on"))
        assertEquals("some words", meta.getString("words"))
        assertEquals(false, meta.containsKey("from"))
        // Nobody signed it.
        assertNull(info.signatures)
        assertNull(info.signingInfo)
    }

    @Test
    fun aPackedManifestIsReadToo() {
        val manifest = binaryXml(
            Tag(
                "manifest",
                mapOf("package" to "com.example.packed", "versionCode" to 3, "versionName" to "1.4.3"),
                listOf(Tag("application", children = listOf(Tag("meta-data", mapOf("name" to "count", "value" to 9))))),
            ),
        )
        val info = packages().getPackageArchiveInfo(jar(manifest = manifest).path, 0)!!
        assertEquals("com.example.packed", info.packageName)
        assertEquals(3, info.versionCode)
        assertEquals(9, info.applicationInfo.metaData.getInt("count"))
    }

    @Test
    fun whatIsNoExtensionIsNull() {
        val packages = packages()
        val plain = File(folder, "a.ext").apply { writeText("not a zip") }
        assertNull(packages.getPackageArchiveInfo(plain.path, 0))
        assertNull(packages.getPackageArchiveInfo(zip(File(folder, "b.ext"), "other" to byteArrayOf()).path, 0))
        assertNull(packages.getPackageArchiveInfo(jar("c.ext", "<manifest/>".toByteArray()).path, 0))
        assertNull(packages.getPackageArchiveInfo(File(folder, "missing.ext").path, 0))
    }

    @Test
    fun aChangedFileIsReadAgainAndARecordSurvivesARestart() {
        val file = jar()
        val packages = packages()
        assertEquals(12, packages.getPackageArchiveInfo(file.path, 0)!!.versionCode)
        jar(manifest = text.replace("versionCode=\"12\"", "versionCode=\"13\"").replace("1.4.12", "1.4.130").toByteArray())
        assertEquals(13, packages.getPackageArchiveInfo(file.path, 0)!!.versionCode)
        drainWrites()
        assertEquals(true, "com.example.reader" in index.readText())
        assertEquals(13, packages().getPackageArchiveInfo(file.path, 0)!!.versionCode)
    }

    @Test
    fun onlyTheHostAppIsInstalled() {
        assertEquals("2.0", packages().getPackageInfo(PhoneApplication.PACKAGE, 0).versionName)
        assertThrows(PackageManager.NameNotFoundException::class.java) { packages().getPackageInfo("com.example.reader", 0) }
    }

    @Test
    fun theLargestPictureIsTheIconAndForgettingDeletesIt() {
        val large = ByteArray(64) { 2 }
        val file = jar(
            more = arrayOf(
                "res/a.png" to ByteArray(8) { 1 },
                "res/b.webp" to large,
                "res/c.xml" to ByteArray(200),
                "assets/d.png" to ByteArray(300),
            ),
        )
        val packages = packages()
        val icon = packages.icon(file)!!
        assertArrayEquals(large, icon.readBytes())
        packages.forget("com.example.reader")
        assertEquals(false, icon.exists())
        assertNull(packages.icon(jar("bare.ext")))
    }

    @Test
    fun aJarRunsAsItIsAndAnApkIsConvertedOnce() {
        val packages = packages()
        val plain = jar()
        assertEquals(listOf(plain), packages.of(plain.path).toList())
        val apk = jar("com.example.apk.ext", more = arrayOf("classes.dex" to droppedConstructorDex()))
        val path = packages.of(apk.path)
        assertEquals(2, path.size)
        assertEquals(code, path[0].parentFile)
        assertEquals(apk, path[1])
        val made = path[0].lastModified()
        assertEquals(path.toList(), packages.of(apk.path).toList())
        assertEquals(made, path[0].lastModified())
        assertEquals(1, code.list()!!.size)
    }

    @Test
    fun codeThatCannotBeConvertedSaysSoAndLeavesNothing() {
        val apk = jar(more = arrayOf("classes.dex" to ByteArray(200) { 7 }))
        assertThrows(ConversionException::class.java) { packages().of(apk.path) }
        assertEquals(0, code.list()!!.size)
    }
}
