# Function call suggestions never complete inside an unfinished string interpolation

**Where:** `iTermSwiftyStringRecognizer`'s `-recogniseTokenInString:currentTokenPosition:` (`sources/Language/iTermSwiftyStringRecognizer.m` until its port to Swift), and the `PrimaryExpression ::= 'SwiftyString'` rule in `sources/Language/iTermFunctionCallSuggester.m`.

**What happens:** when the user types a function call whose string argument ends inside an unfinished interpolation, such as `f("a\(bar(`, the suggester offers nothing for the call being typed inside the interpolation. The suggester's rule returns `truncated_interpolation`, which makes `suggestionsForString:` recurse into the inner expression, only when the token's `truncated` is YES and `endsWithLiteral` is NO. The recognizer sets `endsWithLiteral` and `truncatedPart` on a cut-off string but never sets `truncated`, so the rule always returns `literal` and the code under `truncated_interpolation` in `suggestionsForString:` cannot run.

**Why:** the recognizer's `if (parser.wasTruncated)` block assigns `endsWithLiteral` and `truncatedPart` and has no assignment to `truncated`.

**How to see it:** `ModernTests/iTermSwiftyStringRecognizerTests.swift`, `testTruncatedStrings`: with truncation tolerated, `"ab\(foo` gives a token with `endsWithLiteral` NO and `truncatedPart` `foo`, and `truncated` NO (seen against the Objective-C on 2026-11-28).

**Suggested fix:** set `token.truncated = YES` (in Swift, `token.truncated = true`) in the same block, with a suggester test for `f("a\(bar(` first. Not checked: whether the code under `truncated_interpolation` still works once reached.

**Found:** 2026-11-28, writing the characterization tests for the port of `iTermSwiftyStringRecognizer`.

**Checked against the tree:** 2026-11-28, by reading both files and running the test above.
