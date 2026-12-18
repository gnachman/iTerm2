# Printing the screen, the selection or the buffer leaks the printed text, a temporary text view and the print panel's checkbox controller

**Where:** `-[PTYTextView printContent:]` in `sources/TerminalView/PTYTextView.m`, near line 5533, which is compiled
without ARC; the block is stored by `iTermPrintAccessoryViewController` in `sources/Printing/`.

**What happens:** each time the user prints from a terminal (Print Screen, Print Selection or Print Buffer), the
memory used for that print is never given back: the attributed copy of the printed text, the temporary text view
that holds it for printing, and the controller and view of the “Black and white” checkbox in the print panel. A user
who prints a selection or the whole buffer several times from a session with a long scrollback sees the app's
memory grow by roughly the size of the printed text with each print, until the app quits.

**Why:** for attributed content, which all three print commands produce, `-printContent:` makes an autoreleased
`iTermPrintAccessoryViewController` and sets its `userDidChangeSetting` property, declared `copy`, to a block that
uses the local variables `accessory`, `attributedString` and `tempView`. Without ARC, copying a block retains every
object it captures. So the controller holds the block, the block holds the controller, and nothing ever clears the
block, which is the only thing that would break the cycle. The controller and everything the block captured stay
alive forever.

**How to see it:** a small program compiled without ARC that stores the same kind of block in the controller
showed that neither the controller nor an object the block captured was freed after its autorelease pool drained,
and that both were freed once the block was cleared afterward. In the app, with a long scrollback, choose Print
Buffer, cancel or print, and repeat; a memory graph in Instruments should show one live `iTermPrintAccessoryViewController`, one NSTextView
and one large attributed string per print.

**Suggested fix:** clear the block once the print operation has finished, with `accessory.userDidChangeSetting = nil;`
after `[operation runOperation]`, which breaks the cycle whatever the file's memory management. Declaring the
variable `__block` would also work while the file is compiled without ARC, but would stop working when it moves to
ARC. A test can run the same steps on a controller loaded from its nib and check with a weak reference that the
controller and the captured string are freed.

**Found:** 2026-12-17, by reading `-[PTYTextView printContent:]` and the print panel's accessory controller.

**Checked against the tree:** 2026-12-17, `-[PTYTextView printContent:]` and `iTermPrintAccessoryViewController.h`
and `.m` read; `PTYTextView.m` is in the target compiled without ARC.
