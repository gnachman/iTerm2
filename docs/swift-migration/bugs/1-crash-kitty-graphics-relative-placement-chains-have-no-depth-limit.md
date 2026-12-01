# A long chain of kitty graphics relative placements can overflow the stack

**Where:** `sources/InlineImages/KittyImageController.swift`: `Placement.pixelOrigin(cellSize:finder:)` (near line 170), called through `pixelRect` from `draws()` (near line 1837), and `addingFormsCycle(placement:)` (near line 1473).

**What happens:** a program can build a chain of relative placements of any length, each placed relative to the one before: `a=t,i=1;...` once, then `a=p,i=1,p=1`, then `a=p,i=1,p=k,P=1,Q=k-1` for k = 2, 3, and so on. To find where a placement goes, `pixelOrigin` calls itself once for each ancestor, with no limit on the depth. `draws()` does this for every placement each time the placements change, which happens after every put, on the mutation queue, the thread that executes terminal output (parsing happens on another thread). A deep enough chain overflows that thread's stack and crashes the app. Each command is about 30 bytes, so the input is small.

Building the chain is also slow: each new placement walks its whole chain of ancestors to check for a cycle, and each step of the walk searches all placements; then `draws()` positions every placement, each by walking its ancestors with a search of all placements at each step. So each put costs about the number of placements times the depth times the number of placements, and building the chain grows faster than the cube of its length. A chain of a few thousand links may take long enough that the session appears frozen before the stack overflows. The depth at which the stack overflows was not measured; a secondary thread's stack is commonly 512 KB, which a recursion of a few thousand frames can exhaust.

**Why:** kitty refuses a chain of more than 8 parent references (`PARENT_DEPTH_LIMIT` in `kitty/graphics.c` at tag v0.51.1, with the reply `ETOODEEP:Too many levels of parent references`), and also stops at that depth when it positions placements. iTerm2 has no such limit.

**How to see it:** Seen by reading the code; not run.

**Suggested fix:** refuse a put whose chain of ancestors would be longer than kitty's limit of 8, with kitty's `ETOODEEP` reply, and make `pixelOrigin` stop at the same depth, so that no chain can be deeper than the limit however it was built.

**Found:** 2026-12-01, in the review of the change that matched kitty's replies to kitty graphics commands.

**Checked against the tree:** 2026-12-01, by reading `pixelOrigin`, `draws()`, `addingFormsCycle` and `parentLookup`.
