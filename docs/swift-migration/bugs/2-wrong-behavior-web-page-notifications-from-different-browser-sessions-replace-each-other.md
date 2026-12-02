# Notifications that web pages in different browser sessions post replace and remove each other

**Where:** `sources/Browser/Polyfills/notification-bridge.js`, `generateNotificationId` (near line 34); `sources/Browser/Polyfills/iTermBrowserNotificationHandler.swift`, `showNotification(id:title:body:icon:origin:sessionStableID:)`, `handleCloseNotification(_:)` and `notificationWasClicked(id:webView:)`.

**What happens:** two browser sessions each show a page that has notification permission, and each page posts a notification. Only the second banner stays in Notification Center: the second replaces the first. When either page closes its notification, or the page script closes it on its own 30 seconds after posting it, the other session's banner is removed too. Clicks can also reach the wrong notification:

- After a page reloads, a banner it posted before the reload stays, because its 30-second close timer died with the old page. A click on it runs the handler of the reloaded page's notification with the same ID, if the reloaded page posted that notification in the last 30 seconds and it is still active.
- The script is also loaded into iframes, and each frame numbers its notifications from `iterm_notification_1` too. A click is passed to the main frame only, so a click on an iframe's notification never runs the iframe's `onclick`, and may run the main page's handler for a notification with the same ID.
- After the user takes the session to another site, a banner from the old site stays for the same reason. A click on it can run the new site's handler for a notification with the same ID, telling site B about a click meant for site A.

Separately, the page's `close` event never fires when the user dismisses a banner, because dismissals are reported only for a notification category with the custom dismiss action. The page's own 30-second auto-close fires `close` anyway, so the impact is small.

**Why:** each frame numbers its notifications from 1, as `iterm_notification_1`, `iterm_notification_2` and so on, and the counter starts again whenever the frame loads. The app posts each notification with that ID as the identifier of the request to the user notification center, removes a closed notification by the same identifier, and passes a click to the main frame of whatever page the session shows by then. The user notification center replaces a delivered notification that has the identifier of a new one, and removes every delivered notification with a given identifier, so the identifiers of different sessions, frames and page loads collide.

**How to see it:** Seen by reading the code; not run. To see it, open two browser sessions on pages that call `new Notification("A")` and `new Notification("B")` after permission is granted, and open Notification Center.

**Suggested fix:** post the request with an identifier that is unique across sessions, frames and page loads, for example the page's ID prefixed with a random token that the handler makes for each frame load, and map the page's ID to that identifier so that closing a notification removes only its own banner. Record in the user info whether the message came from the main frame, and before passing a click to the page, compare the user info's origin with the web view's current main-frame origin and drop the click when they differ.

**Found:** 2026-12-02, while fixing clicks on web page notifications, by reading the page script's ID generator and the native code that posts, removes and clicks the notifications.

**Checked against the tree:** 2026-12-02: `generateNotificationId`, the constructor, the 30-second auto-close and `close` in `notification-bridge.js`, and `showNotification`, `handleCloseNotification` and `notificationWasClicked` in `iTermBrowserNotificationHandler.swift`.
