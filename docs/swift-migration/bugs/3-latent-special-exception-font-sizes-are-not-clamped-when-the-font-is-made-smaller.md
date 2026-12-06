# Making the text smaller does not clamp the sizes of special-exception fonts, so a profile can be saved with a size of 0 or less

**Where:** `sources/Fonts/FontTable.swift`, `FontTable.Entry.byAddingPointSize(_:)` (near line 186), called through `Config.byAddingPointSize(_:)` (near line 228) by `fontTable(grownBy:)` (near line 434); compare `-[NSFont it_fontByAddingToPointSize:]` in `sources/Categories/NSFont+iTerm.m` (near line 34), which clamps the main and non-ASCII fonts to 2 through 200 points.

**What happens:** with “Size changes update profile” on, View > Make Text Smaller grows the profile's whole font table by a negative step and saves it (`+[iTermAdjustFontSizeHelper profile:withFontSizeGrownBy:]` in `iTermAdjustFontSizeHelper+Profile.swift`). The main and non-ASCII fonts stop at 2 points, but a special-exception entry that has its own point size keeps going down by one each time, to 1, 0 and negative sizes, and is saved that way in the profile. Today this is latent: how `NSFont(name:size:)` treats a size of 0 or less for that entry (it may substitute a default size) was not checked, so what the user would see is not known. It becomes a visible bug as soon as such a size is drawn as given, or the saved size is read by anything that expects a positive value. The same applies, in the other direction, above 200 points.

**Why:** `Entry.byAddingPointSize(_:)` returns `pointSize + growth` with no bounds, while the main fonts are grown through `it_fontByAddingToPointSize:`, which clamps.

**How to see it:** seen by reading the code; not run. Give a profile a special exception with its own size of 4 points, turn on “Size changes update profile”, choose Make Text Smaller five times, and read the saved font configuration in the profile.

**Suggested fix:** clamp the new size in `Entry.byAddingPointSize(_:)` to the same 2...200 range the main font uses, with a test that shrinks an entry past the lower bound.

**Found:** 2026-12-03, by the reviewer of the day's fix that saves grown special-exception sizes when the font is made bigger.

**Checked against the tree:** 2026-12-03, by reading `Entry.byAddingPointSize(_:)`, `fontTable(grownBy:)`, `it_fontByAddingToPointSize:` and `profile(_:withFontSizeGrownBy:)`.
