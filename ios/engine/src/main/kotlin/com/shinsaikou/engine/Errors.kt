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
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketTimeoutException

/** A refusal that already knows what the app is told. */
internal class CallFailure(val code: String, message: String, val retryable: Boolean = false) : Exception(message)

/** What the app is told about a failure. A wrapped one is unwrapped until something says more. */
internal fun Throwable.toBody(sourceId: String? = null): ErrorBody {
    val chain = generateSequence(this) { error -> error.cause.takeIf { it !== error } }.take(8).toList()
    for (error in chain) {
        when (error) {
            is CallFailure -> return ErrorBody(error.code, error.message.orEmpty(), error.retryable, sourceId = sourceId)
            is ChallengeException ->
                return ErrorBody("CLOUDFLARE", error.message.orEmpty(), true, error.status, error.url, sourceId)
            is HttpException -> {
                val code = if (error.pushback?.challenge == true) "CLOUDFLARE" else if (error.code == 404) "NOT_FOUND" else "HTTP"
                return ErrorBody(code, error.message.orEmpty(), error.code == 429 || error.code >= 500, error.code, sourceId = sourceId)
            }
            is InstallFailedException -> return ErrorBody(error.reason.code(), error.reason.sentence())
            is InvalidStoreAddressException, is StoreAlreadyConfiguredException ->
                return ErrorBody("INVALID_PARAMS", error.message.orEmpty())
            is ConversionException -> return ErrorBody("DEX2JAR_FAILED", error.message.orEmpty(), stack = error.shortStack())
            is ConnectionException -> return ErrorBody("NETWORK", error.message.orEmpty(), error.retryable, sourceId = sourceId)
            is SocketTimeoutException -> return ErrorBody("TIMEOUT", TOO_SLOW, true, sourceId = sourceId)
            is InterruptedIOException -> if (error.message == "timeout") return ErrorBody("TIMEOUT", TOO_SLOW, true, sourceId = sourceId)
            is CancellationException -> return ErrorBody("CANCELLED", "Cancelled", sourceId = sourceId)
        }
    }
    (chain.firstOrNull { it is RepoFetchException } as? RepoFetchException)?.let { error ->
        return when (error.kind) {
            RepoFetchException.Kind.LEGACY_URL_MISMATCH, RepoFetchException.Kind.DECODE ->
                ErrorBody("INVALID_PARAMS", "The address does not lead to a repository index")
            else -> ErrorBody("NETWORK", "The repository could not be reached", true)
        }
    }
    val said = chain.firstNotNullOfOrNull { error -> error.message?.takeIf { it.isNotBlank() } } ?: javaClass.simpleName
    return when {
        sourceId != null -> ErrorBody("SOURCE_EXCEPTION", said, this is IOException, sourceId = sourceId, stack = shortStack())
        this is SerializationException || this is IllegalArgumentException -> ErrorBody("INVALID_PARAMS", said, stack = shortStack())
        else -> ErrorBody("INTERNAL", said, stack = shortStack())
    }
}

private const val TOO_SLOW = "The site took too long to answer"

private fun Throwable.shortStack(): String = stackTraceToString().lines().take(24).joinToString("\n")

private fun InstallRejection.code(): String = when (this) {
    InstallRejection.UNSUPPORTED_LIB_VERSION -> "UNSUPPORTED_LIB"
    InstallRejection.UNSIGNED, InstallRejection.SIGNER_MISMATCH -> "UNTRUSTED"
    InstallRejection.COPY_FAILED -> "INTERNAL"
    else -> "INVALID_EXTENSION"
}

private fun InstallRejection.sentence(): String = when (this) {
    InstallRejection.NOT_AN_EXTENSION -> "The download is not an extension"
    InstallRejection.DOWNGRADE -> "A newer version is already installed"
    InstallRejection.UNSIGNED -> "The extension is not signed, or it was changed after signing"
    InstallRejection.SIGNER_MISMATCH -> "The update is signed by someone else than the installed version"
    InstallRejection.PACKAGE_MISMATCH -> "The download is a different extension than the catalog said"
    InstallRejection.COPY_FAILED -> "The extension could not be saved"
    InstallRejection.UNSUPPORTED_LIB_VERSION -> "The extension needs a different version of Saikou"
}
