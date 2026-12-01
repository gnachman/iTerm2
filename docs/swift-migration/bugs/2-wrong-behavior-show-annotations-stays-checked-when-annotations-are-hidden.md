# View > Show Annotations stays checked after it hides the annotations

**Where:** `-validateMenuItem:` in `sources/TerminalView/PTYTextView.m` (the `showHideNotes:` branch, near line 514), with `-hasAnyAnnotations` and `-anyAnnotationsAreVisible` near line 4726 of the same file; `-[PTYSession textViewToggleAnnotations]` in `sources/PTYSession/PTYSession.m`.

**What happens:** in a session that has at least one annotation, View > Show Annotations is checked. Selecting it hides the notes, but the item stays checked, so the menu says annotations are shown when they are not. In a session with no annotations the item is unchecked whatever the user does.

**Why:** the menu validation sets the item's state from `-hasAnyAnnotations`, which answers YES when the text view has any note view at all, hidden or not. `-anyAnnotationsAreVisible`, declared in `PTYTextView.h` and defined just below, answers whether any note view is not hidden, and nothing calls it. The toggle itself (`textViewToggleAnnotations`) decides by visibility: it hides every note if any is visible and otherwise shows them all.

**How to see it:** add an annotation (`printf '\e]1337;AddAnnotation=hello\a'`), open the View menu (Show Annotations is checked), select it, and open the menu again: still checked. The owner saw the item stay checked on 2026-12-01; that the notes hide at that moment is from reading the toggle, not from his report.

**Suggested fix:** set the item's state from `-anyAnnotationsAreVisible`, with a test of the validation for a session whose only note is hidden.

**Found:** 2026-12-01, by the owner, while checking a QA report about Add Annotation at Cursor (that report, a note added from the menu with no visible editor on one test VM, was not reproduced and is not filed).

**Checked against the tree:** 2026-12-01: the `showHideNotes:` validation, both predicates, their users, and the toggle.
