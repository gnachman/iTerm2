package com.googlecode.iterm2.companion.media

/**
 * Absolute, overflow-adjusted line addressing for scrollback browsing. Mirrors
 * CompanionHistoryWindow.swift.
 *
 * Lines have an absolute number that never changes as scrollback grows or is
 * trimmed, so cached history tiles keyed by absolute line stay valid. The window
 * is the currently available span [firstAbsLine, firstAbsLine + lineCount).
 * firstAbsLine equals the session's total scrollback overflow, so it only grows.
 */
class CompanionHistoryWindow(
    /** Oldest available absolute line (the total scrollback overflow). */
    val firstAbsLine: Long,
    lineCount: Int,
) {
    /** Number of lines available from [firstAbsLine]. Never negative. */
    val lineCount: Int = maxOf(0, lineCount)

    /** One past the newest available absolute line. */
    val endAbsLine: Long get() = firstAbsLine + lineCount

    /** Whether an absolute line is available (not evicted, in range). */
    fun contains(absLine: Long): Boolean = absLine >= firstAbsLine && absLine < endAbsLine

    /** The buffer-relative index of an absolute line, or null if it is outside the window. */
    fun relativeLine(forAbs: Long): Int? = if (contains(forAbs)) (forAbs - firstAbsLine).toInt() else null

    /** The absolute line for a buffer-relative index. */
    fun absLine(forRelative: Int): Long = firstAbsLine + forRelative

    /** A covered absolute range. */
    data class Range(val absLine: Long, val count: Int)

    /**
     * Clamps the request [absLine, absLine + count) to the window. Returns the
     * covered range, or null if it does not overlap the window at all.
     */
    fun clamped(absLine: Long, count: Int): Range? {
        if (count <= 0) return null
        val start = maxOf(absLine, firstAbsLine)
        val end = minOf(absLine + count, endAbsLine)
        if (end <= start) return null
        return Range(start, (end - start).toInt())
    }

    override fun equals(other: Any?) =
        other is CompanionHistoryWindow && firstAbsLine == other.firstAbsLine && lineCount == other.lineCount

    override fun hashCode() = 31 * firstAbsLine.hashCode() + lineCount

    override fun toString() = "CompanionHistoryWindow(firstAbsLine=$firstAbsLine, lineCount=$lineCount)"
}
