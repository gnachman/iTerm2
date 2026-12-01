# With Size Changes Update Profile on, zooming a browser session does not save the zoom to its profile

**Where:** `+[iTermAdjustFontSizeHelper adjustProfileFontSizeBy:]` in `sources/Fonts/iTermAdjustFontSizeHelper.m` (near line 83).

**What happens:** with View > Size Changes Update Profile turned on, Make Text Bigger or Make Text Smaller in a browser session zooms the page, but the browser profile's Page Zoom (`Browser Zoom`) is not changed. Other sessions with that profile keep the old zoom, new sessions open at the old zoom, and after quitting the profile still has its old value. For a terminal session the same command does save the new font size to the profile, which is what the menu item promises.

**Why:** `adjustProfileFontSizeBy:` first changes the session itself through `-[PTYSession changeFontSizeDirection:]`, which writes `KEY_BROWSER_ZOOM` into the session's own copy of the profile along with the font keys (near line 9344 of `sources/PTYSession/PTYSession.m`). It then builds a grown font table from each shared profile with `fontTableGrownBy:`, whose `browserZoom` is grown too (`FontTable.fontTable(grownBy:)`, near line 444 of `sources/Fonts/FontTable.swift`), but copies only `KEY_NORMAL_FONT`, `KEY_NON_ASCII_FONT` and `KEY_FONT_CONFIG` into the profile it saves. The grown zoom is dropped. Nothing excludes browser sessions from this path: Make Text Bigger and Smaller already reach them, and the session-only path treats the zoom as part of the font size.

**How to see it:** open a browser session on a profile with Page Zoom 100, turn on View > Size Changes Update Profile, press Cmd-= three times (the page goes to 115 percent), quit, and read the profile's `Browser Zoom`: it is still 100. Seen on a test VM on 2026-11-30 in a build of this tree; the code is the same in origin/master.

**Suggested fix:** also set `profile[KEY_BROWSER_ZOOM] = @(fontTable.browserZoom * 100.0)` next to the font keys, the same form `changeFontSizeDirection:` uses, with a test that growing a browser profile by one step raises its saved zoom by 5.

**Found:** 2026-11-30, by hands-on QA of browser zoom on a test VM.

**Checked against the tree:** 2026-12-01: `adjustProfileFontSizeBy:`, `-[PTYSession changeFontSizeDirection:]`, and `fontTable(grownBy:)` and `fontTable(forProfile:)` in `FontTable.swift`.
