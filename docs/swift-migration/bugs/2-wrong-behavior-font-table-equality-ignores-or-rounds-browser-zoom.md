# Font table equality ignores or rounds the browser zoom

**Where:** `FontTable.isEqual(_:)` in `sources/Fonts/FontTable.swift`; `-setFontTable:...` in `sources/PTYSession/PTYSession.m`.

**What happens (by reading, not run):** when neither table has a non-ASCII font, `isEqual` returns before comparing `browserZoom`. When both have one, it compares `round(browserZoom)` of a ratio, so 1.0 through 1.49 compare equal. `-setFontTable:...` returns early for equal tables, skipping its assignment to `browserViewController.zoom`, so a change that alters only the zoom is dropped on that route.

**Effect on a user:** unconfirmed. The browser's profile observer also applies `KEY_BROWSER_ZOOM`, which may cover every case a user can reach.

**Suggested fix:** compare `browserZoom` exactly and before the non-ASCII guard, with a test of two tables differing only in zoom first.

**Found:** 2026-11-28, by a reviewer of the browser profile observer change.

**Checked against the tree:** 2026-11-28, by reading only.
