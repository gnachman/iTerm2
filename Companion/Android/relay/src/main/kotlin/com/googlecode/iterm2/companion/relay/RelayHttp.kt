package com.googlecode.iterm2.companion.relay

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * A fixed User-Agent for every outbound relay request. Mirrors
 * CompanionUserAgent.swift: OkHttp's default ("okhttp/<version>") and anything
 * naming the app build or OS version would let the relay fingerprint or
 * correlate a user, so this value is constant across users and versions.
 */
object CompanionUserAgent {
    const val VALUE = "iTerm2Companion-Android"
}

/**
 * The shared HTTP client for relay and shard-map traffic. Mirrors
 * CompanionURLSession.swift: it REFUSES redirects. None of these endpoints
 * legitimately answers 3xx, and following one would re-send the request (with
 * its headers and body) to a host the server names, which a compromised relay
 * or CDN edge could use to redirect egress. A refused redirect surfaces to the
 * caller as the 3xx response itself.
 */
object RelayHttp {
    val client: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .build()
    }

    /** Header names the relay checks. */
    const val ROOM_HEADER = "x-relay-room"
    const val OWNER_HEADER = "x-relay-owner"
}

/**
 * Runs the call without blocking a thread, cancelling it if the coroutine is
 * cancelled. The response must be closed by the caller.
 */
internal suspend fun Call.await(): Response =
    suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation { cancel() }
        enqueue(
            object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    continuation.resumeWithException(e)
                }

                override fun onResponse(call: Call, response: Response) {
                    continuation.resume(response) { _, value, _ -> value.close() }
                }
            },
        )
    }
