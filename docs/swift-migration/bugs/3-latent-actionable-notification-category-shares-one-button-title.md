# Every notification with an action button shares one category, so a later title replaces the button of earlier notifications

**Where:** `-[iTermNotificationController postNotificationWithTitle:detail:callbackNotificationName:callbackNotificationUserInfo:actionButtonTitle:]` in `sources/Notifications/iTermNotificationController.m` (near line 308), which registers a category named `actionable` with one action whose title is the button title passed in, by passing the user notification center a set holding only that category, which replaces every category registered before.

**What happens:** each notification posted with an action button registers the category `actionable` again, with that notification's button title, and the user notification center draws the buttons of a delivered notification from the category registered now. If two notifications with different button titles are posted, the first one, still in Notification Center, shows the second one's title. Today only one caller passes a button title (“Disable”, on the notification that debug logging is on, in `iTermApplicationDelegate.m`), so nothing shows yet; a second caller with another title would show the wrong button on the older notification.

**Why:** the category's identifier is the same for every title.

**How to see it:** seen by reading the code; not run.

**Suggested fix:** derive the category identifier from the button title (for example `actionable.` followed by the title), or register one category per caller with a fixed identifier, so that each delivered notification keeps its own button. Because the user notification center's `setNotificationCategories` replaces the whole set, each registration must pass every category still in use. A test needs a seam that records the categories registered, then posts two notifications with different titles and checks that both categories are registered with their own titles.

**Found:** 2026-12-05, noticed while fixing the web notification iframe and dismissal bug by day.

**Checked against the tree:** 2026-12-05, by reading the code named above and searching `sources/` for callers that pass `actionButtonTitle:`.
