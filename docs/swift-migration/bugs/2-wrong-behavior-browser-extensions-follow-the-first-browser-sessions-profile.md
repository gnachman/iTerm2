# Browser extension settings follow the profile of whichever browser session opened first

**On hold indefinitely (the owner, 2026-12-09):** “Browser extension development is on hold indefinitely, so file that away and don’t bring it up again until it is resumed.” Do not work on this, do not raise it with the owner, and do not list it in a report or among the things waiting on him, until he says extension work has resumed. He had already deferred the design on 2026-11-28 (“I’d prefer to defer this decision”).

**Where:** `iTermBrowserUserState.instance(for:configuration:profileObserver:profileMutator:)` in `sources/Browser/Core/iTermBrowserUserState.swift`, `iTermBrowserExtensionManager` in `sources/Browser/Extensions/iTermBrowserExtensionManager.swift`, and `becomeBrowser` in `sources/PTYSession/PTYSession.swift`, which builds the observer and mutator.

**What happens:** every regular browser session shares one user state and so one extension manager. `instance(for:...)` returns the existing state and ignores the observer and mutator of each later session. The manager therefore reads the active extension list and the extensions folder from the profile the first browser session had when it was created (its divorced copy in the sessions model), and writes a toggle to that session's original shared profile. Consequences seen by reading:

- A browser session on profile B, opened after one on profile A, shows and toggles A's extensions; B's list is never consulted while the state lives.
- After the first session switches profiles (Edit Session > Use Selected Profile), the manager keeps reading the old copy; a toggle writes the old profile.
- After the first session's original profile is deleted, a toggle does nothing (`iTermProfilePreferenceMutator` finds no profile), while the settings page reports success.

**Owner's direction (2026-11-28):** "Mutations need to go through the session." and "different profiles should load different extensions". The decision on the design is deferred: "Extensions are not enabled outside of dev and are only partly implemented, so I'd prefer to defer this decision". Do not work on this until the owner takes it up.

**Why the manager is shared:** it owns each extension's single background page (hosted in the user state's hidden container), the router for messages between tabs and that page, and extension storage in the per-user browser database, so one manager per browser session would split an extension's tabs apart. A design that fits the owner's direction keeps that runtime per user and makes activation per session: each session reports the extension ids its own profile enables, content scripts go only into that session's web view, a background page runs while any live session enables its extension, and a toggle writes the asking session's profile. Not checked: whether `BrowserExtensionActiveManager` in WebExtensionsFramework can activate an extension for some web views only; the extensions folder is also a profile key and needs a rule.

**Material:** a session-backed write path (the session writes the shared profile it follows now and its own copy, with three tests) was written and withdrawn because it dropped writes once the first session was deallocated. It is kept as `round2-mutator.patch` with its failing run in the orchestrator's `tmp/kept/browser-observer/`.

**Found:** 2026-11-28, reviewing the change that made a browser session's zoom, triggers and Instant Replay follow the session's profile.

**Checked against the tree:** 2026-11-28, by reading; `BrowserSessionProfileObserverTests.testSharedStateObserverKeepsObservingTheProfileTheSessionHadAtCreation` pins the observer half.
