# A floating hotkey window covers the Character Viewer when macOS is not in English

While the Character Viewer (Edit > Emoji & Symbols) is open, a floating hotkey window is supposed to move below it and to stay open when it loses focus. When macOS runs in a language other than English, both stop about a second after the viewer opens.

**Where:** `iTermWindowHacks` in `sources/FixBrokenAppleCrap/`, which looks for the viewer's window, and its caller, `-[iTermApplication orderFrontCharacterPalette:]` in `sources/AppKit/iTermApplication.m` (near line 1162).

**What happens:** Someone whose Mac is in German has a floating hotkey window and chooses Emoji & Symbols while it is focused. The hotkey window drops to the floating level at once, so the viewer shows in front. One second later the hotkey window goes back up to just under the menu bar's level, which is above the viewer, and covers the part of the viewer it overlaps. From then on a click that takes focus from the hotkey window can also hide it automatically.

**Why:** `iTermWindowHacks` recognizes the viewer by comparing each window's `kCGWindowOwnerName` with “Emoji & Symbols”. That name is the owning app's localized bundle name, and the viewer's is translated: “Emoji & Symbole” in German, “Emoji et symboles” in French. The first check, after one second, therefore finds no viewer, so the app decides that the viewer has closed and stops checking.

**How to see it:** Not run with the viewer itself. A small test app with a German bundle name was seen to have that German name as its `kCGWindowOwnerName` when run in German, and the viewer's translated names are in `InfoPlist.loctable` in `/System/Library/Input Methods/CharacterPalette.app`. To see it in the app, set macOS to German, focus a floating hotkey window, and choose Emoji & Symbols from the Edit menu.

**Suggested fix:** Recognize the viewer by its process instead of its name: take `kCGWindowOwnerPID` and compare the bundle identifier of that running application with `com.apple.CharacterPaletteIM`.

**Found:** 2026-12-11, while porting `iTermWindowHacks` to Swift.

**Checked against the tree:** 2026-12-11, by reading the two files named above and `-[iTermProfileHotKey floatingLevel]`.
