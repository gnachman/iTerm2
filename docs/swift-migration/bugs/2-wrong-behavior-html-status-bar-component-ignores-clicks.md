# A script's status bar component in HTML format ignores clicks

**Where:** `iTermStatusBarRPCProvidedAttributedTextComponent` in `sources/StatusBar/Components/iTermStatusBarRPCProvidedTextComponent.m`: its `-newTextField` (line 769) is the only place that calls `-[iTermStatusBarRPCProvidedTextComponentCommon initializeTextField:]` (line 246), which installs the click recognizer that calls `-onClick:` (line 533).

**What happens:** the attributed component's view is an `iTermAttributedStringView`; nothing ever calls its `-newTextField`, so the recognizer is never installed. The component does not implement `-statusBarComponentHandlesClicks`, so the container view (`iTermStatusBarContainerView.m` line 65) installs no recognizer either. A click on it does nothing. The plain-text component works, because `iTermStatusBarTextComponent.m` line 147 calls `-newTextField`. The warnings at lines 408 and 554 also get a nil window, so they are not attached to the terminal window.

**How a user gets there:** a Python script registers a status bar component with `format=Format.HTML` and an `onclick` handler (`api/library/python/iterm2/iterm2/statusbar.py`, lines 188 and 318). Clicking the component never runs the handler. If the script fails and the component shows the bug glyph, clicking it cannot open the error dialog with “Launch Script”.

**How to see it:** seen by reading the code; not run in the app.

**Suggested fix:** install the recognizer on the attributed component's own view (or have it answer YES to `-statusBarComponentHandlesClicks` and route the click to the shared `-onClick:`), and pass the view's window to the warnings. Test first by sending a click to the HTML-format component and expecting the RPC click to be invoked.

**Found:** 2026-12-16, by the reviewer of the `iTermStatusBarAttributedTextComponent` dossier.

**Checked against the tree:** 2026-12-16, at ca809b563.
