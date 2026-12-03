# Making the font bigger or smaller saves the special exceptions at their old sizes

**Where:** `FontTable.fontTable(grownBy:)` in `sources/Fonts/FontTable.swift`, near line 442; its callers `-[PTYSession changeFontSizeDirection:]` in `sources/PTYSession/PTYSession.m`, near line 9314, and `+[iTermAdjustFontSizeHelper adjustProfileFontSizeBy:]` in `sources/Fonts/iTermAdjustFontSizeHelper.m`, near line 101.

**What happens:** when a special-exceptions entry in the font configuration has its own point size, making the font bigger or smaller grows that entry's size in the session's font table but writes the old size to the profile. The session's table and the profile then disagree. The next time a table is built from the profile, for example when profiles are reloaded, the special-exception font goes back to its old size while the main font keeps its new size. `adjustProfileFontSizeBy:` writes the same stale string into the shared profile, so every session using that profile gets the old special-exception size after the reload it posts.

**Why:** `fontTable(grownBy:)` passes `config.map { ($0.stringValue, $0.byAddingPointSize(delta)) }` to the initializer. `$0` is the old configuration, so the string (which becomes `configString`) describes the ungrown configuration, while the parsed configuration (which becomes `config`) is the grown one. Both callers save `configString` under `KEY_FONT_CONFIG`.

**How to see it:** seen by reading the code; not run. Only an entry with a `pointSize` is affected, because `Entry.byAddingPointSize` returns an entry without one unchanged. The Special Exceptions window never sets `pointSize` (`SpecialExceptionsWindowController.swift`, the entries built near lines 64 and 216), so only a configuration edited by hand or imported with a `pointSize` reaches this. That is why the severity is latent.

**Suggested fix:** compute the grown configuration once and use it for both members of the tuple, so that `configString` is the grown configuration's `stringValue`. A test can grow a table built from a configuration string whose entry has a `pointSize` and check that `configString` parses to the grown size.

**Found:** 2026-11-30, by the reviewer of the change that compares browser zooms within a tolerance in `FontTable.isEqual`.

**Checked against the tree:** 2026-12-01, by reading `fontTable(grownBy:)`, `Entry.byAddingPointSize`, `Config.stringValue` and `Config.makeTuple` in `FontTable.swift`, the two callers named above, and the entry construction in `SpecialExceptionsWindowController.swift`.
