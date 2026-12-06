# A web page can read the notification bridge's secret by replacing Array.prototype.slice

**Where:** `sources/Browser/Polyfills/notification-bridge.js`, `createSecureHandler` (near line 314), which checks the secret and then calls `Array.prototype.slice.call(arguments, 1)`; the app calls these handlers with the secret as the first argument from `iTermBrowserNotificationHandler.swift` (`notificationWasClicked(id:webView:)`, `updatePermissionState(for:webView:)` and `handlePermissionRequest`).

**What happens:** the bridge script runs in the page's own JavaScript world, and its handlers on `window.iTermNotificationHandler` refuse a call that does not pass the per-session secret. But after a call passes the check, the handler hands the whole `arguments` object, the secret at index 0 included, to `Array.prototype.slice`, which the page can replace. A page that sets `Array.prototype.slice` to its own function before the app next calls a handler (on a permission answer or a click) receives the secret. With it the page can call the handlers itself, for example to fire click events on its own notifications or set the permission its script reports, and can send messages that carry the secret to the app.

**Why:** the script was hardened against pages calling the handlers without the secret, and it freezes its own objects, but it still calls built-in methods that live on prototypes the page controls. `slice` is the one that receives the secret. Other calls after the check (`implementation.apply`, the `Map` methods) receive only the remaining arguments. Not checked: whether the page can also replace `postMessage` on WebKit's message handler prototype, which every message the script sends goes through with the secret in it.

**How to see it:** seen by reading the code; not run. A page that runs `Array.prototype.slice = function() { console.log(this[0]); return []; }` and then asks for notification permission should log the secret when the answer arrives.

**Suggested fix:** copy the remaining arguments with a plain indexed loop, which calls no method the page can replace (a reference to `slice` saved when the script starts would still be invoked through `Function.prototype.call`, which the page can also replace), and check every other built-in the script calls with the secret in reach the same way. Moving the check and the secret out of the page's world would be stronger, but the polyfill has to replace the page's own `Notification`, so whether that can be done was not looked at. Severity is low: the app checks the page's permission for every notification it posts whatever the secret says.

**Found:** 2026-12-05, noticed while fixing the web notification iframe and dismissal bug by day.

**Checked against the tree:** 2026-12-05, by reading the bridge script and the handler's calls into it.
