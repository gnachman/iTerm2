#!/usr/bin/env python3
"""Checks iterm2.move_session_beside and the deprecated move_session.

Run it with tests/move_session_beside.sh, which sets up a venv that uses the
iterm2 module in this repo and points it at the development build.

For each case it opens a tab with two panes, A and B, moves B next to A, and
checks the tab's split tree: whether the divider is vertical, and whether B
comes before A (left or above) or after it (right or below).
"""

import sys

import iterm2
from iterm2 import NavigationDirection as Side


async def make_pair(window):
    """Returns (tab, a, b) for a new tab split into two panes."""
    tab = await window.async_create_tab()
    a = tab.current_session
    b = await a.async_split_pane(vertical=True)
    return tab, a, b


async def layout(app, tab_id, a, b):
    """Returns (vertical, b_first) for a tab holding exactly a and b."""
    await app.async_refresh()
    root = app.get_tab_by_id(tab_id).root
    ids = [getattr(child, "session_id", None) for child in root.children]
    if sorted(ids, key=str) != sorted([a.session_id, b.session_id]):
        raise RuntimeError(f"unexpected split tree: {ids}")
    return root.vertical, ids[0] == b.session_id


async def run_case(app, window, label, move, want_vertical, want_b_first):
    tab, a, b = await make_pair(window)
    try:
        await move(app, a, b)
        vertical, b_first = await layout(app, tab.tab_id, a, b)
    finally:
        await tab.async_close(force=True)
    ok = (vertical, b_first) == (want_vertical, want_b_first)

    def describe(v, first):
        return ("left of A" if first else "right of A") if v else (
            "above A" if first else "below A")

    result = "PASS" if ok else "FAIL"
    print(f"{result}  {label}: B is {describe(vertical, b_first)}"
          + ("" if ok else f", expected {describe(want_vertical, want_b_first)}"))
    return ok


def beside(side):
    async def move(app, a, b):
        await app.async_move_session_beside(b, a, side)
    return move


def legacy(vertical, before):
    async def move(app, a, b):
        await app.async_move_session(b, a, vertical, before)
    return move


async def main(connection):
    print(f"iterm2 module {iterm2.__version__} from {iterm2.__file__}")
    print(f"protocol version {connection.iterm2_protocol_version}")
    app = await iterm2.async_get_app(connection)
    window = app.current_terminal_window
    if window is None:
        window = await iterm2.Window.async_create(connection)

    cases = [
        ("move_session_beside LEFT", beside(Side.LEFT), True, True),
        ("move_session_beside RIGHT", beside(Side.RIGHT), True, False),
        ("move_session_beside ABOVE", beside(Side.ABOVE), False, True),
        ("move_session_beside BELOW", beside(Side.BELOW), False, False),
        # The deprecated function must keep its old behavior, including
        # before working backwards for horizontal splits.
        ("move_session vertical before", legacy(True, True), True, True),
        ("move_session vertical after", legacy(True, False), True, False),
        ("move_session horizontal before (frozen: below)",
         legacy(False, True), False, False),
        ("move_session horizontal after (frozen: above)",
         legacy(False, False), False, True),
    ]
    results = [await run_case(app, window, *case) for case in cases]

    try:
        await iterm2.async_invoke_function(
            connection,
            'iterm2.move_session_beside(session: "x", destination: "y", side: "sideways")')
        print("FAIL  invalid side was accepted")
        results.append(False)
    except iterm2.RPCException as e:
        print(f"PASS  invalid side is rejected: {e}")
        results.append(True)

    failures = results.count(False)
    print(f"\n{len(results) - failures} passed, {failures} failed")
    if failures:
        sys.exit(1)


iterm2.run_until_complete(main)
