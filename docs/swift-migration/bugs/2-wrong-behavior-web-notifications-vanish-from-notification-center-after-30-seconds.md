# A web page's notification disappears from Notification Center 30 seconds after it is posted

**Where:** `sources/Browser/Polyfills/notification-bridge.js`, the `iTermNotification` constructor's “Auto-cleanup after 30 seconds” timer (near line 172), which calls the notification's `close()`; `close()` (near line 246) posts a `close` message, and `handleCloseNotification(_:)` in `sources/Browser/Polyfills/iTermBrowserNotificationHandler.swift` (near line 231) answers it with `removeDeliveredNotifications(withIdentifiers:)`.

**What happens:** a notification that a page in a browser session posts with `new Notification(...)` is removed from Notification Center 30 seconds later, whether or not the user has seen it. A user who was away from the Mac finds nothing in Notification Center. The page also gets a `close` event and its `onclose` handler runs after 30 seconds, as if the user had dismissed it, so a page that tracks its notifications believes they were closed.

**Why:** the timer was written to release the script's record of the notification, but it does so by calling `close()`, which is the page's way of withdrawing the notification, so the app removes the delivered banner too.

**How to see it:** seen by reading the code; not run. Open `sources/Browser/Demos/notifications-demo.html` in a browser session, grant permission, post a notification, and look in Notification Center after 30 seconds.

**Suggested fix:** remove the timer, or let it drop only the script's own bookkeeping without posting `close` or firing the close event. The script's records are already released when the user clicks the notification and when the page goes away (a notification the user clears in Notification Center is never reported, so its record stays until the page goes away), and the app removes every web notification when the page navigates, its web view is torn down or the app quits, so nothing accumulates. A test can post a notification and check that no removal is requested and no close event fires when the timer would have run, with the timer's delay injected so that the test does not wait.

**Found:** 2026-12-05, noticed while fixing the web notification iframe and dismissal bug by day.

**Checked against the tree:** 2026-12-05, by reading the two files named above.
