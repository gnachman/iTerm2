#!/usr/bin/env python3
"""Checks profile_guid in create_tab, create, and split_pane.

Run it with tests/profile_guid.sh, which sets up a venv that uses the iterm2
module in this repo and points it at the development build.

It gives a session local changes to its profile, including a name no profile
in Settings has, and shows that creating a tab by that name fails. Then it
checks the two kinds of GUID a script can pass:

- The session's own copy of its profile (Profile.guid). New tabs, windows and
  splits get the local changes, get GUIDs of their own, and still follow edits
  to the shared profile for settings that were not changed locally.
- The profile in Settings (Profile.original_guid, or any profile's GUID). New
  sessions use that profile itself.
"""

import sys

import iterm2

LOCAL_NAME = "profile_guid_check local copy"
LOCAL_SCROLLBACK = 1234

results = []


def check(label, ok, detail=""):
    results.append(ok)
    print(("PASS  " if ok else "FAIL  ") + label + ("" if ok or not detail else f": {detail}"))


async def expect_failure(label, coroutine, status):
    try:
        await coroutine
        check(label, False, "succeeded")
    except (iterm2.CreateTabException, iterm2.CreateWindowException,
            iterm2.SplitPaneException) as e:
        check(label, str(e) == status, f"got {e}, expected {status}")


async def check_copy(label, session, copy_profile, shared_guid):
    profile = await session.async_get_profile()
    check(f"{label} has the local name", profile.name == LOCAL_NAME, profile.name)
    check(f"{label} has the local scrollback",
          profile.scrollback_lines == LOCAL_SCROLLBACK, profile.scrollback_lines)
    check(f"{label} has a GUID of its own",
          profile.guid not in (copy_profile.guid, shared_guid), profile.guid)
    check(f"{label} follows the shared profile",
          profile.original_guid == shared_guid, profile.original_guid)
    return profile


async def main(connection):
    print(f"iterm2 module {iterm2.__version__} from {iterm2.__file__}")
    print(f"protocol version {connection.iterm2_protocol_version}")
    app = await iterm2.async_get_app(connection)
    window = app.current_terminal_window
    if window is None:
        window = await iterm2.Window.async_create(connection)

    shared = await iterm2.Profile.async_get_default(connection)
    tabs = []
    windows = []
    try:
        # The GUID of a profile in Settings gives that profile itself.
        plain_tab = await window.async_create_tab(profile_guid=shared.guid)
        tabs.append(plain_tab)
        plain = plain_tab.current_session
        profile = await plain.async_get_profile()
        check("a shared profile's GUID gives that profile",
              profile.guid == shared.guid and profile.name == shared.name,
              f"{profile.guid} {profile.name}")

        # Give a session local changes, a name no profile has among them.
        source_tab = await window.async_create_tab(profile=shared.name)
        tabs.append(source_tab)
        source = source_tab.current_session
        change = iterm2.LocalWriteOnlyProfile()
        change.set_name(LOCAL_NAME)
        change.set_scrollback_lines(LOCAL_SCROLLBACK)
        await source.async_set_profile_properties(change)
        copy_profile = await source.async_get_profile()
        check("the modified session has a copy with a GUID of its own",
              copy_profile.guid != shared.guid and copy_profile.original_guid == shared.guid,
              f"{copy_profile.guid} {copy_profile.original_guid}")

        # The reported failure: a tab can't be created by the copy's name.
        await expect_failure("creating a tab by the copy's name fails",
                             window.async_create_tab(profile=copy_profile.name),
                             "INVALID_PROFILE_NAME")

        # original_guid gives the profile in Settings, without the local changes.
        tab = await window.async_create_tab(profile_guid=copy_profile.original_guid)
        tabs.append(tab)
        profile = await tab.current_session.async_get_profile()
        check("the copy's original_guid gives the shared profile",
              profile.guid == shared.guid and profile.name == shared.name,
              f"{profile.guid} {profile.name}")

        # guid gives the copy, local changes included.
        tab = await window.async_create_tab(profile_guid=copy_profile.guid)
        tabs.append(tab)
        tab_profile = await check_copy("new tab", tab.current_session, copy_profile,
                                       shared.guid)

        new_window = await iterm2.Window.async_create(connection,
                                                      profile_guid=copy_profile.guid)
        windows.append(new_window)
        await check_copy("new window", new_window.current_tab.current_session,
                         copy_profile, shared.guid)

        # Split a different session than the one whose copy it is.
        split = await plain.async_split_pane(vertical=True, profile_guid=copy_profile.guid)
        split_profile = await check_copy("split of another session", split,
                                         copy_profile, shared.guid)
        check("the split's GUID differs from the new tab's",
              split_profile.guid != tab_profile.guid)

        # A copy of a copy: the new tab's own GUID works too.
        tab = await window.async_create_tab(profile_guid=tab_profile.guid)
        tabs.append(tab)
        await check_copy("copy of a copy", tab.current_session, tab_profile, shared.guid)

        # Edit the shared profile. A copy should take the change for a setting it did not
        # change locally, and keep its own name.
        old_blink = bool(shared.blinking_cursor)
        await shared.async_set_blinking_cursor(not old_blink)
        try:
            profile = await split.async_get_profile()
            check("a copy takes a shared-profile edit",
                  bool(profile.blinking_cursor) == (not old_blink), profile.blinking_cursor)
            check("a copy keeps its local name after the edit",
                  profile.name == LOCAL_NAME, profile.name)
        finally:
            await shared.async_set_blinking_cursor(old_blink)

        await expect_failure("create_tab rejects both a name and a GUID",
                             window.async_create_tab(profile=shared.name,
                                                     profile_guid=shared.guid),
                             "CONFLICTING_PROFILE_SOURCES")
        await expect_failure("create_tab rejects an unknown GUID",
                             window.async_create_tab(profile_guid="no-such-guid"),
                             "INVALID_PROFILE_GUID")
        await expect_failure("split_pane rejects both a name and a GUID",
                             plain.async_split_pane(profile=shared.name,
                                                    profile_guid=shared.guid),
                             "CONFLICTING_PROFILE_SOURCES")
        await expect_failure("split_pane rejects an unknown GUID",
                             plain.async_split_pane(profile_guid="no-such-guid"),
                             "INVALID_PROFILE_GUID")
    finally:
        for t in tabs:
            await t.async_close(force=True)
        for w in windows:
            await w.async_close(force=True)

    failures = results.count(False)
    print(f"\n{len(results) - failures} passed, {failures} failed")
    if failures:
        sys.exit(1)


iterm2.run_until_complete(main)
