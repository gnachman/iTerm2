# Open Quickly's preview of a browser session is a blank rectangle

**Where:** `-[iTermSessionPreviewPanel showForSession:title:detail:parentFrame:parentWindow:]` (near line 115 of `sources/OpenQuickly/iTermSessionPreviewPanel.m`), which takes its image from `-[PTYSession terminalContentSnapshot]` (near line 10047 of `sources/PTYSession/PTYSession.m`).

**What happens:** when a browser session is the highlighted row in Open Quickly, the preview beside the list shows a rectangle filled with a terminal background color instead of the web page. Terminal sessions get a real picture of their contents.

**Why:** `terminalContentSnapshot` renders the session's terminal text view (`renderImageWithLines:includeMargins:backgroundColor:showCursor:`), falling back to a Metal frame or a snapshot of the session view. It has no branch for a browser session, whose content is the web view in its browser view controller, so it renders an empty terminal grid. `-[PTYTab contentSnapshot]` (near line 2867 of `sources/TerminalView/PTYTab.m`) uses the same method, so a tab preview that includes a browser pane is probably blank there too; that was not tried.

**How to see it:** open a browser session on a page, open Open Quickly, type part of the page title so the session's row is highlighted, and look at the preview. Seen on a test VM on 2026-11-30 in a build of this tree and, identically, in a build of origin/master.

**Suggested fix:** for a browser session, take the preview from the web view (for example `WKWebView.takeSnapshot(with:completionHandler:)`, which is asynchronous, so the panel would set its image when the snapshot arrives), or show the page's favicon and title instead of an image.

**Found:** 2026-11-30, by hands-on QA of browser sessions on a test VM.

**Checked against the tree:** 2026-12-01: `iTermSessionPreviewPanel.m` (`showForSession:...` and `showWithCacheKey:...`), `-[iTermOpenQuicklyWindowController refreshPreview]` and `previewSessionForRow:`, and `-[PTYSession terminalContentSnapshot]`.
