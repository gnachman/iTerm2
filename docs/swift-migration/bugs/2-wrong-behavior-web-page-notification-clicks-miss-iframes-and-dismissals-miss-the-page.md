# A click on an iframe's web notification never reaches the iframe, and dismissing a banner never tells the page

**Where:** `sources/Browser/Polyfills/iTermBrowserNotificationHandler.swift`, `notificationWasClicked(id:webView:)` (near line 211) and `showNotification(id:title:body:icon:origin:sessionStableID:)`; `sources/Browser/Polyfills/notification-bridge.js`, `handleNotificationClick` and `close`.

**What happens:**

- A page in a browser session embeds an iframe that has notification permission, and the iframe posts a notification. When the user clicks the banner, the session is revealed but the iframe's `onclick` handler and click listeners never run.
- When the user dismisses a banner (the Close button or a swipe in Notification Center), the page's `close` event does not fire and its `onclose` handler does not run. The page's own 30-second auto-close fires `close` later anyway, so the visible impact is small.
- A banner posted before the page reloaded, or before the session went to another site, stays in Notification Center until the user clears it, because the old page's 30-second close timer died with it. A click on it reveals the session and runs nothing in the page. This matches other browsers; it is recorded here so that it is not taken for a regression.

**Why:** the notification script runs in every frame, and each frame keeps its own map of active notifications. `notificationWasClicked` calls the page's click handler with `safelyCallAsyncJavaScript` and no frame, so the call reaches only the main frame, whose map does not hold the iframe's notification. Nothing records which frame posted a notification. Dismissals are reported to the app only for a notification whose category has the custom dismiss action, and web page notifications are posted without a category, so the app never learns of a dismissal and never calls the page's `handleNotificationClose`.

**How to see it:** seen by reading the code; not run. Open a browser session on a page with an iframe from an origin that has notification permission, have the iframe call `new Notification("A")` with an `onclick` handler, and click the banner: the handler does not run.

**Suggested fix:** keep the `WKFrameInfo` of the frame that posted each notification, keyed by its ID, and pass the click to that frame (the `in frame:` form of `callAsyncJavaScript`), dropping the click if the frame is gone. For dismissals, post web notifications with a category that has `customDismissAction` and pass a dismissal to the posting frame's `handleNotificationClose`.

**Found:** 2026-12-02, while fixing clicks on web page notifications, by reading the page script and the native code that posts and clicks the notifications. Split out on 2026-12-03 from the bug about notifications from different sessions replacing each other, which was fixed.

**Checked against the tree:** 2026-12-03: `notificationWasClicked` and `showNotification` in `iTermBrowserNotificationHandler.swift`, `handleNotificationClick`, `handleNotificationClose` and the 30-second auto-close in `notification-bridge.js`, and the `actionable` category in `iTermNotificationController.m`.
