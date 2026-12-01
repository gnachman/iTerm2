# A kitty graphics feature query (e=) is treated as an ordinary query

**Waiting on the owner:** a truthful answer needs a list, for each action, of the keys and values iTerm2 supports, and iTerm2 has no single place that says so: the parser accepts keys that the controller ignores. Should such a table be added beside the key parser in `KittyImageCommand.swift`, with tests that keep it in step with the controller?

**Where:** `sources/InlineImages/KittyImageCommand.swift` (the key parser, which has no `e` key) and `sources/InlineImages/KittyImageController.swift`, `execute(command:)` and `executeTransmit`.

**What happens:** kitty lets a program ask which features the terminal supports by sending a query with `e=<action>`, for example `a=q,i=1,e=T,U=1`. kitty transmits nothing and replies `i=1,e=T,U=1;OK`, echoing each key it supports for that action, so a program can tell which features it may use. iTerm2 ignores `e=` and handles the command as an ordinary query of the payload, which is usually empty, so the program gets an error about the image data instead of a list of features, and cannot tell a terminal without feature queries from one that supports none of the keys.

**Why:** feature queries are not implemented. In kitty's `kitty/graphics.c` at tag v0.51.1, `grman_handle_command` answers a query whose `report_supported` field is set with `finish_command_response_with_keys` and the keys from `supported_keys_for_query`, before it loads any data and without touching a chunked transmission in progress. The query needs an image id like any other query; `q=1` or more suppresses the reply, since the reply is `OK`; and an action letter kitty does not know is answered with `OK` and no `e=`, which tells the program that the action is not supported.

**How to see it:** Seen by reading the code (kitty's graphics.c v0.51.1 and KittyImageController.swift); not run.

**Suggested fix:** parse `e=` and, for a query that has it, reply as `supported_keys_for_query` does, echoing only the keys iTerm2 really supports for that action. iTerm2 would leave out the actions `f`, `a` and `c` (no animation), the formats 8 and 16, the key `N` (not parsed at all), the keys `S` and `O` (parsed but never used), and the delete values `f` and `F`.

**Found:** 2026-12-01, while matching iTerm2's replies to kitty's.

**Checked against the tree:** 2026-12-01: no code reads an `e` key in the kitty graphics command.
