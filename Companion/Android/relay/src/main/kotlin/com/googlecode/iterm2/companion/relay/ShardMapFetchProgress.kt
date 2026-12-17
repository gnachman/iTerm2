package com.googlecode.iterm2.companion.relay

import java.net.SocketTimeoutException
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext

/**
 * A running record of one shard-map fetch: when each source started and how
 * each has failed so far. The error a failed fetch throws is built from it, and
 * it outlives cancellation, so a caller that gives up early can still say what
 * happened to each source. Times are monotonic milliseconds from the loader's
 * clock. Mirrors ShardMapFetchProgress.swift.
 *
 * @param urls every source, primary first.
 */
internal class ShardMapFetchProgress(private val urls: List<String>) {
    private val lock = Any()
    private val startTimes = HashMap<Int, Long>()
    private val succeeded = HashSet<Int>()
    private val failures = HashMap<Int, ShardMapFetchError.Attempt>()

    /** Null while the fetch runs; then whether it produced a map. */
    private var finishedSuccessfully: Boolean? = null
    private var abandonedAt: Long? = null

    fun started(index: Int, at: Long) {
        synchronized(lock) { startTimes[index] = at }
    }

    fun succeeded(index: Int) {
        synchronized(lock) { succeeded.add(index) }
    }

    /** A source failed, or served a map that was no use. Cancelled fetches are recorded too. */
    fun failed(index: Int, error: Throwable, durationSeconds: Double? = null) {
        val attempt = ShardMapFetchError.Attempt(urls[index], error, durationSeconds, isMirror = index > 0)
        synchronized(lock) { failures[index] = attempt }
    }

    /**
     * The error for a fetch in which no source produced a usable map: every
     * failure, primary first. Cancelled fetches are left out unless they are all there is.
     */
    fun failure(): ShardMapFetchError {
        val all = synchronized(lock) { failures.keys.sorted().mapNotNull { failures[it] } }
        val informative = all.filter { ShardMapFetchError.isFailureWorthLogging(it.error) }
        return ShardMapFetchError(informative.ifEmpty { all })
    }

    fun finish(succeeded: Boolean) {
        synchronized(lock) { finishedSuccessfully = succeeded }
    }

    /** The caller gave up with the fetch undecided. Waiting sources stay in the report, but their wait stops growing. */
    fun abandon(at: Long) {
        synchronized(lock) {
            if (finishedSuccessfully == null && abandonedAt == null) abandonedAt = at
        }
    }

    /**
     * The failures so far plus, unless the fetch finished, no response from
     * each source still waiting. Null after a success, or when nothing failed
     * and nothing is waiting.
     */
    fun report(now: Long): ShardMapFetchError? {
        val attempts = synchronized(lock) {
            if (finishedSuccessfully == true) return null
            val reference = abandonedAt ?: now
            urls.indices.mapNotNull { index ->
                val failure = failures[index]
                if (failure != null) {
                    return@mapNotNull if (ShardMapFetchError.isFailureWorthLogging(failure.error)) failure else null
                }
                val start = startTimes[index]
                if (finishedSuccessfully != null || start == null || index in succeeded) return@mapNotNull null
                val waited = (reference - start) / 1000.0
                val error: Throwable = if (waited < MINIMUM_CONCLUSIVE_WAIT_SECONDS) {
                    ShardMapLoaderException.CutShort()
                } else {
                    SocketTimeoutException("timed out")
                }
                ShardMapFetchError.Attempt(urls[index], error, waited, isMirror = index > 0)
            }
        }
        return if (attempts.isEmpty()) null else ShardMapFetchError(attempts)
    }

    companion object {
        /**
         * A source that waited less than this when the fetch was abandoned was
         * not given a fair chance, so it is reported as cut short, not unresponsive.
         */
        const val MINIMUM_CONCLUSIVE_WAIT_SECONDS = 15.0
    }
}

/**
 * Marks out one caller's resolve so that, when the caller's own timeout fires,
 * it can ask what its fetch found even if another caller has since started a
 * fetch on the same loader. Add it to the coroutine context around both the
 * resolve and the call to failureSoFar(). Mirrors ShardMapFetchScope.
 */
class ShardMapFetchScope : AbstractCoroutineContextElement(Key) {
    companion object Key : CoroutineContext.Key<ShardMapFetchScope>

    @Volatile
    internal var progress: ShardMapFetchProgress? = null
}
