package com.shinsaikou.engine

import android.webkit.ValueCallback
import okhttp3.Cookie
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

class CookieStoreTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private val file get() = File(folder, "cookies.json")
    private fun store() = CookieStore(file)
    private val site = "https://example.com/"

    private fun CookieStore.set(value: String, url: String = site) = setCookie(url, value)

    @Test
    fun aDomainCookieReachesSubdomainsAndAHostCookieDoesNot() {
        val store = store()
        store.set("wide=1; Domain=example.com")
        store.set("narrow=2")
        assertEquals(setOf("wide=1", "narrow=2"), store.getCookie(site)!!.split("; ").toSet())
        assertEquals("wide=1", store.getCookie("https://img.example.com/"))
        assertNull(store.getCookie("https://badexample.com/"))
        assertNull(store.getCookie("https://example.org/"))
    }

    @Test
    fun aPathCookieStaysUnderItsPathAndTheMoreExactOneComesFirst() {
        val store = store()
        store.set("id=root; Path=/")
        store.set("id=deep; Path=/a/b")
        assertEquals("id=deep; id=root", store.getCookie("https://example.com/a/b/c"))
        assertEquals("id=root", store.getCookie("https://example.com/a/bc"))
    }

    @Test
    fun secureCookiesAreNotSentInTheClear() {
        val store = store()
        store.set("s=1; Secure")
        assertNull(store.getCookie("http://example.com/"))
        assertEquals("s=1", store.getCookie(site))
    }

    @Test
    fun theSameNameReplacesAndAPastDateRemoves() {
        val store = store()
        store.set("id=1")
        store.set("id=2")
        assertEquals("id=2", store.getCookie(site))
        store.set("id=; Max-Age=0")
        assertNull(store.getCookie(site))
        assertEquals(false, store.hasCookies())
        store.set("old=1; Expires=Wed, 01 Jan 2020 00:00:00 GMT")
        assertEquals(false, store.hasCookies())
    }

    @Test
    fun aBareHostNameIsAnAddressToo() {
        val store = store()
        store.setCookie("example.com", "a=1; Domain=example.com")
        assertEquals("a=1", store.getCookie(".example.com"))
        assertEquals("a=1", store.getCookie("www.example.com"))
        store.setCookie("not a host", "b=1")
        store.setCookie(site, "")
        assertNull(store.getCookie("not a host"))
        assertEquals("a=1", store.getCookie(site))
    }

    @Test
    fun removingSessionCookiesLeavesTheDatedOnes() {
        val store = store()
        store.set("session=1")
        store.set("dated=2; Max-Age=3600")
        val told = mutableListOf<Boolean>()
        store.removeSessionCookies(ValueCallback { told += it })
        assertEquals("dated=2", store.getCookie(site))
        store.removeSessionCookies(ValueCallback { told += it })
        store.removeAllCookies(ValueCallback { told += it })
        assertNull(store.getCookie(site))
        assertEquals(listOf(true, false, true), told)
    }

    @Test
    fun cookiesSurviveARestartWithTheirRules() {
        val first = store()
        first.set("session=1")
        first.set("wide=2; Domain=example.com; Secure; HttpOnly; Max-Age=3600")
        first.set("deep=3; Path=/a")
        first.flush()
        val second = store()
        assertEquals("wide=2", second.getCookie("https://img.example.com/"))
        assertNull(second.getCookie("http://img.example.com/"))
        assertEquals("deep=3; session=1; wide=2".split("; ").toSet(), second.getCookie("https://example.com/a")!!.split("; ").toSet())
        // A cookie without an end date is still one after the restart.
        second.removeSessionCookies(null)
        assertEquals("wide=2", second.getCookie("https://example.com/a"))
    }

    @Test
    fun removalIsSaved() {
        val first = store()
        first.set("a=1")
        first.flush()
        first.removeAllCookies(null)
        first.flush()
        assertEquals(false, store().hasCookies())
    }

    @Test
    fun anExpiredOrUnusableSavedCookieIsDropped() {
        file.writeText(
            """[
                {"name":"gone","value":"1","domain":"example.com","expiresAt":1000},
                {"name":"odd","value":"1","domain":"not a host"},
                {"name":"good","value":"1","domain":".example.com"}
            ]""",
        )
        assertEquals("good=1", store().getCookie(site))
    }

    @Test
    fun aDamagedFileStartsEmptyAndIsWrittenOver() {
        file.writeText("[{\"name\":")
        val store = store()
        assertEquals(false, store.hasCookies())
        store.add(listOf(Cookie.Builder().name("a").value("1").domain("example.com").build()))
        store.flush()
        assertEquals("a=1", store().getCookie(site))
    }
}
