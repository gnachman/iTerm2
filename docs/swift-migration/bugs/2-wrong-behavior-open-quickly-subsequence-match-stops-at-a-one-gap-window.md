# Open Quickly's subsequence matcher settles for a match with one gap before finding a tighter one

**Where:** `iTermMinimumSubsequenceMatcher.bestIndexes()`, the loop that walks candidate matches for `indexSet(forDocument:)` (exposed to Objective-C as `-indexSetForDocument:`), the test `span == queryChars.count` near line 152, in `sources/DataStructuresAlgorithms/iTermMinimumSubsequenceMatcher.swift`.

**What happens:** for the query “ab” and the document “xa_bab”, the matcher answers offsets 1 and 3 instead of the contiguous 4 and 5. Open Quickly scores a match that does not start the document as 0.5 divided by one more than its number of gaps, so the document gets 0.25 instead of 0.5, ranks lower than it should, and the highlighted letters are the scattered ones.

**Why:** the loop stops early when the span of the current match, the last matched offset minus the first, equals the query's length. A contiguous match of n letters has a span of n - 1, so the test never fires for one; it fires for a match of n letters with exactly one gap, and the search ends before reaching a later contiguous match.

**How to see it:** `ModernTests/iTermMinimumSubsequenceMatcherTests.swift`, `testTheSearchStopsAtAWindowOneLongerThanTheQuery`, which pins the present result.

**Suggested fix:** stop when the span equals the query's length minus one (a contiguous match cannot be beaten), with a test first that expects 4 and 5 for “xa_bab”.

**Found:** 2026-11-29, writing the characterization tests for the port of `iTermMinimumSubsequenceMatcher`.

**Checked against the tree:** 2026-11-30, by reading `bestIndexes()`, `advanceIndexes()` and `currentSpan()` in the Swift class and the test above.
