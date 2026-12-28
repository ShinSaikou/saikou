package com.shinsaikou.engine

import com.shinsaikou.extensions.loader.InstallRejection
import com.shinsaikou.extensions.model.InstallFailedException
import com.shinsaikou.extensions.repo.RepoFetchException
import com.shinsaikou.extensions.store.InvalidStoreAddressException
import com.shinsaikou.extensions.store.StoreAlreadyConfiguredException
import eu.kanade.tachiyomi.network.ChallengeException
import eu.kanade.tachiyomi.network.HttpException
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerializationException
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketTimeoutException

class ErrorsTest {
    private fun code(error: Throwable, sourceId: String? = null) = error.toBody(sourceId).code

    @Test
    fun anHttpStatusIsKeptAndOnlyBusyOnesAreWorthRetrying() {
        val expected = mapOf(
            404 to ("NOT_FOUND" to false),
            403 to ("HTTP" to false),
            429 to ("HTTP" to true),
            500 to ("HTTP" to true),
            503 to ("HTTP" to true),
        )
        expected.forEach { (status, result) ->
            val body = HttpException(status).toBody("3")
            assertEquals(result.first, body.code, "$status")
            assertEquals(result.second, body.retryable, "$status")
            assertEquals(status, body.httpStatus)
            assertEquals("3", body.sourceId)
        }
    }

    @Test
    fun aBrowserCheckNamesThePageToOpen() {
        val body = ChallengeException("https://example.com/check", 403).toBody("8")
        assertEquals("CLOUDFLARE", body.code)
        assertEquals("https://example.com/check", body.url)
        assertEquals(403, body.httpStatus)
        assertEquals(true, body.retryable)
    }

    @Test
    fun noNetworkAndSlowSites() {
        val gone = ConnectionException("Offline", retryable = true).toBody("1")
        assertEquals("NETWORK", gone.code)
        assertEquals("Offline", gone.message)
        assertEquals(true, gone.retryable)
        assertEquals("TIMEOUT", code(SocketTimeoutException("read")))
        assertEquals("TIMEOUT", code(InterruptedIOException("timeout")))
        // Interrupted for another reason is not a slow site.
        assertEquals("INTERNAL", code(InterruptedIOException("interrupted")))
    }

    @Test
    fun aWrappedCauseSaysMoreThanItsWrapper() {
        assertEquals("NETWORK", code(RuntimeException(IOException(ConnectionException("down", true))), "1"))
        assertEquals("NOT_FOUND", code(RuntimeException("while reading", HttpException(404))))
        assertEquals("CANCELLED", code(IOException(CancellationException())))
        assertEquals("DEX2JAR_FAILED", code(RuntimeException(ConversionException("no", IOException()))))
    }

    @Test
    fun aRefusalKeepsItsOwnCode() {
        val body = CallFailure("FILTER_MISMATCH", "changed", retryable = true).toBody("2")
        assertEquals("FILTER_MISMATCH", body.code)
        assertEquals("changed", body.message)
        assertEquals(true, body.retryable)
        assertEquals("2", body.sourceId)
    }

    @Test
    fun installRejectionsMapToCodes() {
        val expected = mapOf(
            InstallRejection.UNSUPPORTED_LIB_VERSION to "UNSUPPORTED_LIB",
            InstallRejection.UNSIGNED to "UNTRUSTED",
            InstallRejection.SIGNER_MISMATCH to "UNTRUSTED",
            InstallRejection.COPY_FAILED to "INTERNAL",
            InstallRejection.DOWNGRADE to "INVALID_EXTENSION",
            InstallRejection.NOT_AN_EXTENSION to "INVALID_EXTENSION",
            InstallRejection.PACKAGE_MISMATCH to "INVALID_EXTENSION",
        )
        assertEquals(InstallRejection.entries.toSet(), expected.keys)
        expected.forEach { (reason, code) ->
            val body = InstallFailedException(reason).toBody()
            assertEquals(code, body.code, reason.name)
            assert(body.message.isNotBlank() && reason.name !in body.message)
        }
    }

    @Test
    fun aBadOrTakenCatalogAddressIsInvalid() {
        assertEquals("INVALID_PARAMS", code(InvalidStoreAddressException()))
        assertEquals("INVALID_PARAMS", code(StoreAlreadyConfiguredException()))
    }

    @Test
    fun aCatalogThatCannotBeReadSaysWhetherItIsTheAddressOrTheNetwork() {
        fun body(kind: RepoFetchException.Kind) = RepoFetchException("https://example.com/index.pb", kind).toBody()
        assertEquals("INVALID_PARAMS", body(RepoFetchException.Kind.DECODE).code)
        assertEquals("INVALID_PARAMS", body(RepoFetchException.Kind.LEGACY_URL_MISMATCH).code)
        assertEquals("NETWORK", body(RepoFetchException.Kind.NETWORK).code)
        assertEquals(true, body(RepoFetchException.Kind.HTTP).retryable)
    }

    @Test
    fun anythingElseIsTheSourcesOrTheEnginesFault() {
        val source = RuntimeException("no element").toBody("4")
        assertEquals("SOURCE_EXCEPTION", source.code)
        assertEquals("no element", source.message)
        assertEquals(false, source.retryable)
        assertNotNull(source.stack)
        assertEquals(true, IOException("broken pipe").toBody("4").retryable)

        assertEquals("INVALID_PARAMS", code(IllegalArgumentException("bad")))
        assertEquals("INVALID_PARAMS", code(SerializationException("bad")))
        assertEquals("INTERNAL", code(IllegalStateException("bad")))
        assertNull(IllegalStateException("bad").toBody().sourceId)
    }

    @Test
    fun anErrorWithoutWordsUsesItsCausesOrItsName() {
        assertEquals("inner", RuntimeException(null, IllegalStateException("inner")).toBody().message)
        assertEquals("NullPointerException", NullPointerException().toBody().message)
    }

    @Test
    fun aCauseThatPointsAtItselfEnds() {
        class Loop : RuntimeException("loop") {
            override val cause: Throwable get() = this
        }
        assertEquals("loop", Loop().toBody().message)
    }
}
