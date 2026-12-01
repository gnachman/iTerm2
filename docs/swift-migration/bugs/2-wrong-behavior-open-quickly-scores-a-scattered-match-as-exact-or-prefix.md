# Open Quickly scores a scattered match as an exact match or a prefix

**Where:** `-[iTermOpenQuicklyModel qualityOfMatchWithMatcher:document:indexSet:]` in `sources/OpenQuickly/iTermOpenQuicklyModel.m`, near line 1488. It is called from `-scoreUsingMatcher:...` near line 1443 with the lowercased document; the offset mapping added there for highlighting runs after scoring and does not change the score.

**What happens:** the query “ab” against the document “axb” matches offsets 0 and 2 and scores 1.0, the score meant for a query equal to the document. The query “ab” against “a_bxyz” scores 0.9, the score meant for a prefix. Both rank above documents that really contain the query as a substring (0.5), so Open Quickly can list a looser match first.

**Why:** the method scores 1 when the first matched index is 0 and the last is the document's last offset, and 0.9 when the first matched index is 0, without checking that the matched indexes are contiguous. Only the third case, for matches that do not start the document, counts gaps.

**How to see it:** seen by reading the code; not run.

**Suggested fix:** require the index set to be one contiguous range (one range when enumerated) before giving 1.0 or 0.9, and score other matches that start at 0 by their gaps like the rest, with a test first.

**Found:** 2026-11-29, in review of the port of `iTermMinimumSubsequenceMatcher`.

**Checked against the tree:** 2026-12-01, by reading `-qualityOfMatchWithMatcher:document:indexSet:` (which now skips a nil index set from the matcher but scores matches as before), its caller and `-numberOfGapsInIndexSet:`.
