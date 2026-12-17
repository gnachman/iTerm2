package com.googlecode.iterm2.companion.relay

import kotlinx.coroutines.CancellationException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketException
import java.net.UnknownHostException
import java.security.cert.CertificateException
import javax.net.ssl.SSLException
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException
import kotlin.math.roundToLong

/** Why one shard-map source could not be used. Mirrors ShardMapLoaderError in ShardMapLoader.swift. */
sealed class ShardMapLoaderException(message: String) : Exception(message) {
    /** The configured map URL could not be turned into a request URL. */
    class InvalidResolverURL(val url: String) : ShardMapLoaderException("invalid resolver URL $url")

    /** The response was not an ordinary HTTP response. */
    class BadResponse : ShardMapLoaderException("bad response")

    /** A non-2xx HTTP status (including a refused redirect). */
    class HttpStatus(val status: Int) : ShardMapLoaderException("HTTP $status")

    /** The body did not decode as a shard map. */
    class MalformedMap : ShardMapLoaderException("malformed map")

    /** The request itself failed, described as text. */
    class RequestFailed(val description: String) : ShardMapLoaderException(description)

    /** A source served a map older than one this device has already seen. */
    class OutdatedMap(val served: Long, val latestSeen: Long) :
        ShardMapLoaderException("outdated map v$served (seen v$latestSeen)")

    /** The caller gave up before this source had waited long enough for its silence to mean anything. */
    class CutShort : ShardMapLoaderException("cut short")
}

/**
 * Thrown when no source (the resolver or any mirror) produced a usable shard
 * map. Records every attempt so the failure can be explained in plain
 * language, naming each server and what went wrong. Mirrors ShardMapFetchError.swift.
 */
class ShardMapFetchError(
    /** One per source that failed, primary first. */
    val attempts: List<Attempt>,
) : Exception() {
    class Attempt(
        val url: String,
        val error: Throwable,
        /** How long the attempt ran before failing, in seconds, when measured. */
        val durationSeconds: Double? = null,
        /** Whether this source is a mirror rather than the primary. */
        val isMirror: Boolean = false,
    )

    /**
     * True when every decisive attempt failed in a way this network likely
     * caused, so another network may help.
     */
    val isNetworkFailure: Boolean
        get() {
            val decisive = attempts.map { diagnosis(it.error, it.durationSeconds).blame }.filter { it != Blame.INCONCLUSIVE }
            return decisive.isNotEmpty() && decisive.all { it == Blame.NETWORK }
        }

    /** One sentence naming every server tried and why each failed, plus advice when it was the network. */
    val summary: String
        get() {
            val namesPrimary = attempts.any { !it.isMirror }
            val clauses = attempts.map { attempt ->
                val host = host(attempt.url)
                val source = when {
                    !attempt.isMirror -> host
                    namesPrimary -> "its mirror $host"
                    else -> "the mirror $host"
                }
                "$source because ${diagnosis(attempt.error, attempt.durationSeconds).reason}"
            }
            val sentence = "Couldn’t get the list of relay servers from " +
                joinedAsAlternatives(clauses, ", or from ") + "."
            return if (isNetworkFailure) "$sentence $ADVICE" else sentence
        }

    /** For each server, its host and what went wrong in plain words, one paragraph each. */
    val details: String
        get() = attempts.joinToString("\n\n") {
            "${host(it.url)}: ${diagnosis(it.error, it.durationSeconds).explanation}"
        }

    override val message: String
        get() = summary

    internal enum class Blame { NETWORK, NOT_NETWORK, INCONCLUSIVE }

    internal class Diagnosis(val reason: String, val explanation: String, val blame: Blame)

    companion object {
        private const val ADVICE = "Try another network or a VPN."

        /** The summary when the whole fetch ran out of time before any source finished. */
        fun noAnswerSummary(urls: List<String>, withinSeconds: Double): String {
            val sources = urls.mapIndexed { index, url -> if (index == 0) host(url) else "its mirror ${host(url)}" }
            val from = if (sources.isEmpty()) "" else " from " + joinedAsAlternatives(sources, " or from ")
            return "Couldn’t get the list of relay servers$from within ${seconds(withinSeconds)}. $ADVICE"
        }

        /** The details to go with [noAnswerSummary]. */
        fun noAnswerDetails(urls: List<String>, withinSeconds: Double): String =
            urls.joinToString("\n\n") {
                "${host(it)}: ${diagnosis(java.net.SocketTimeoutException("timed out"), withinSeconds).explanation}"
            }

        /** Whole seconds, rounded and never less than one. */
        internal fun seconds(duration: Double): String {
            val count = maxOf(1L, duration.roundToLong())
            return if (count == 1L) "1 second" else "$count seconds"
        }

        internal fun host(url: String): String =
            try {
                java.net.URI(url).host ?: url
            } catch (_: java.net.URISyntaxException) {
                url
            }

        /** “a”, “a, or from b”, “a, from b, or from c”. */
        internal fun joinedAsAlternatives(items: List<String>, separator: String): String {
            if (items.size <= 2) return items.joinToString(separator)
            return items.dropLast(1).joinToString(", from ") + separator + items.last()
        }

        internal fun diagnosis(error: Throwable, durationSeconds: Double?): Diagnosis =
            when (error) {
                is ShardMapLoaderException -> loaderDiagnosis(error, durationSeconds)
                is ShardMap.ValidationException -> Diagnosis(
                    "its server list was incomplete or inconsistent",
                    "The server sent a server list that was incomplete or inconsistent.",
                    Blame.NOT_NETWORK,
                )
                is CancellationException -> Diagnosis(
                    "the request was cancelled",
                    "The request was cancelled before it finished.",
                    Blame.NOT_NETWORK,
                )
                is IOException -> networkDiagnosis(error, durationSeconds)
                else -> Diagnosis(
                    "of an error (“$error”)",
                    error.toString(),
                    Blame.NOT_NETWORK,
                )
            }

        private fun loaderDiagnosis(error: ShardMapLoaderException, durationSeconds: Double?): Diagnosis =
            when (error) {
                is ShardMapLoaderException.HttpStatus -> {
                    val answer = "(HTTP ${error.status}, ${statusText(error.status)})"
                    Diagnosis(
                        "it answered with an error $answer",
                        "The server answered with an error $answer.",
                        Blame.NOT_NETWORK,
                    )
                }
                is ShardMapLoaderException.MalformedMap -> Diagnosis(
                    "its reply wasn’t the server list",
                    "The server answered, but not with the server list. " +
                        "A captive portal (such as a Wi-Fi sign-in page) or a filtering proxy may have replaced the response.",
                    Blame.NETWORK,
                )
                is ShardMapLoaderException.BadResponse -> Diagnosis(
                    "its reply wasn’t an ordinary web response",
                    "The reply wasn’t an ordinary web response.",
                    Blame.NETWORK,
                )
                is ShardMapLoaderException.InvalidResolverURL -> Diagnosis(
                    "its address isn’t valid",
                    "“${error.url}” isn’t a valid address.",
                    Blame.NOT_NETWORK,
                )
                is ShardMapLoaderException.RequestFailed -> Diagnosis(
                    "of an error (“${error.description}”)",
                    error.description,
                    Blame.NOT_NETWORK,
                )
                is ShardMapLoaderException.OutdatedMap -> Diagnosis(
                    "its copy is out of date",
                    "This copy of the server list is out of date (version ${error.served}; " +
                        "this device has already seen version ${error.latestSeen}). " +
                        "It may not have caught up with a recent change yet.",
                    Blame.INCONCLUSIVE,
                )
                is ShardMapLoaderException.CutShort -> {
                    val waited = durationSeconds?.let { " after ${seconds(it)}" } ?: ""
                    Diagnosis(
                        "it wasn’t given enough time to respond",
                        "Time ran out$waited, before this server had a fair chance to answer. " +
                            "This says little about whether it can be reached.",
                        Blame.INCONCLUSIVE,
                    )
                }
            }

        /** The JVM's network exceptions, in place of URLError codes. */
        private fun networkDiagnosis(error: IOException, durationSeconds: Double?): Diagnosis =
            when (error) {
                is UnknownHostException -> Diagnosis(
                    "its address couldn’t be looked up",
                    "Couldn’t look up the server’s address. " +
                        "This network’s DNS may be blocking the name or failing to resolve it.",
                    Blame.NETWORK,
                )
                is ConnectException, is NoRouteToHostException -> Diagnosis(
                    "the connection was refused",
                    "The address was found, but the app couldn’t connect to it. " +
                        "The connection was refused or blocked.",
                    Blame.NETWORK,
                )
                // SocketTimeoutException, and OkHttp's call timeout.
                is InterruptedIOException -> {
                    val waited = durationSeconds?.let { "No response after ${seconds(it)}." } ?: "No response."
                    Diagnosis(
                        durationSeconds?.let { "it didn’t respond within ${seconds(it)}" } ?: "it didn’t respond",
                        "$waited The request went out but nothing came back, " +
                            "which usually means a firewall or filter on this network is silently dropping the traffic.",
                        Blame.NETWORK,
                    )
                }
                is SSLPeerUnverifiedException -> certificateDiagnosis()
                is SSLHandshakeException ->
                    if (error.cause is CertificateException) certificateDiagnosis() else secureConnectionDiagnosis()
                is SSLException -> secureConnectionDiagnosis()
                is SocketException -> Diagnosis(
                    "the connection dropped",
                    "The connection dropped partway through.",
                    Blame.NETWORK,
                )
                else -> {
                    val text = error.message
                    Diagnosis(
                        text?.let { "of an error (“$it”)" } ?: "the request failed",
                        text ?: "The request failed.",
                        Blame.NETWORK,
                    )
                }
            }

        private fun certificateDiagnosis() = Diagnosis(
            "its security certificate wasn’t trusted",
            "The server’s security certificate wasn’t trusted. " +
                "A captive portal, proxy, or filter may be intercepting the connection.",
            Blame.NETWORK,
        )

        private fun secureConnectionDiagnosis() = Diagnosis(
            "a secure connection couldn’t be set up",
            "Couldn’t set up a secure connection. " +
                "Something on this network may be interfering with encrypted traffic.",
            Blame.NETWORK,
        )

        /** Lowercase reason phrases, as HTTPURLResponse.localizedString(forStatusCode:) gives them. */
        internal fun statusText(status: Int): String =
            when (status) {
                301 -> "moved permanently"
                302 -> "found"
                303 -> "see other"
                307 -> "temporary redirect"
                308 -> "permanent redirect"
                400 -> "bad request"
                401 -> "unauthorized"
                403 -> "forbidden"
                404 -> "not found"
                408 -> "request timed out"
                410 -> "no longer exists"
                429 -> "too many requests"
                500 -> "internal server error"
                502 -> "bad gateway"
                503 -> "service unavailable"
                504 -> "gateway timed out"
                in 300..399 -> "redirected"
                in 400..499 -> "client error"
                in 500..599 -> "server error"
                else -> "unknown status"
            }

        /** False for a cancelled fetch, which is how every losing race source ends. */
        internal fun isFailureWorthLogging(error: Throwable): Boolean = error !is CancellationException
    }
}
