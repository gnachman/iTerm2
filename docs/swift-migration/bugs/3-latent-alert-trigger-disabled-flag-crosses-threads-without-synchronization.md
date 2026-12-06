# The Show Alert trigger's “disabled” flag is written on the main thread and read on the mutation queue without synchronization

**Where:** `sources/Triggers/AlertTrigger.m`: the `disabled_` instance variable, read in `-performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:` (near line 47) and written by the block that `-showAlertWithMessage:inSession:` (near line 78) hands to the session.

**What happens:** today nothing visible. When the user answers a Show Alert trigger's alert with “Disable This Alert”, the flag is set on the main thread while the same trigger object may be matching text on the mutation queue. A `BOOL` written and read this way is a data race: the mutation queue may keep seeing the old value for a while, and a thread sanitizer reports it. If the flag ever becomes more than a single byte (for example an object, or a pair of fields that must agree), the race could produce wrong behavior or a crash.

**Why:** for a regex match, `performActionWithCapturedStrings:...` runs on the mutation queue, where the session's text trigger evaluator lives, and reads `disabled_` there. The alert itself is shown by `-[PTYSession triggerSideEffectShowAlertWithMessage:rateLimit:disable:]`, a side effect run on the main thread, and its “Disable This Alert” button calls the `disable` block there, which sets `self->disabled_ = YES` on the same trigger object. No lock, atomic or queue hop orders the two.

**How to see it:** seen by reading the code; not run.

**Suggested fix:** make the flag atomic (for example an `std::atomic<BOOL>` or `atomic_bool`), or have the `disable` block hop to the mutation queue before setting it.
**Found:** 2026-11-30, by reading the class. The same reading suggested that the lazily created rate limiter (`-rateLimit`) could be created twice by a regex match and an event at once; that is not so, because `-rateLimit` is called only from `showAlertWithMessage:inSession:`, which for one trigger object always runs on one thread: the mutation queue for text matches (`-[VT100ScreenMutableState scheduleTriggerCallback:]` runs its block there), the main thread for event triggers, and event triggers are separate objects that `iTermEventTriggerEvaluator.loadFromProfileArray(_:)` builds for itself.

**Checked against the tree:** 2026-11-30: `AlertTrigger.m`, `-[VT100ScreenMutableState scheduleTriggerCallback:]` and its `triggerSession:showAlertWithMessage:rateLimit:disable:`, the same methods in `VT100Screen.m`, `-[PTYSession triggerSideEffectShowAlertWithMessage:rateLimit:disable:]`, and `iTermEventTriggerEvaluator.swift`.
