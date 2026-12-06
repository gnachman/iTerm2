#!/usr/bin/env python3
"""Checks that a toolbelt web view retries a load its server wasn't up for.

Run it with tests/toolbelt_web_view_retry.sh, which sets up a venv that uses
the iterm2 module in this repo and points it at the development build.

A script that restarts registers its web view tool again, often before its
server is listening. The tool used to stay blank until it was hidden and shown
again. This registers a tool while nothing is listening, starts the server a
moment later, and waits for the web view to fetch the page. Then it does the
same for a repeat registration of the same URL, which is what a restarted
script does.

The tool only exists while the toolbelt is showing, so the script shows it in
the development build's current window.
"""

import asyncio
import socket
import sys

import iterm2

IDENTIFIER = "com.iterm2.tests.toolbelt-web-view-retry"
NAME = "Retry Check"
# The retrier backs off to 8 seconds between tries, so a fetch comes well within this.
WAIT_FOR_FETCH = 30
SERVER_DELAY = 1.5

PAGE = b"<!DOCTYPE html><html><body>Retry check</body></html>"


class Server:
    def __init__(self, port):
        self.port = port
        self.fetched = asyncio.Event()
        self._server = None

    async def start(self):
        self.fetched.clear()
        self._server = await asyncio.start_server(self._handle, "127.0.0.1", self.port)

    async def stop(self):
        self._server.close()
        await self._server.wait_closed()

    async def _handle(self, reader, writer):
        request = await reader.readuntil(b"\r\n\r\n")
        if request.startswith(b"GET / "):
            self.fetched.set()
        writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n"
                     + f"Content-Length: {len(PAGE)}\r\nConnection: close\r\n\r\n".encode()
                     + PAGE)
        await writer.drain()
        writer.close()


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


async def show_toolbelt(connection):
    identifier = iterm2.MainMenu.View.Toolbelt.SHOW_TOOLBELT.value.identifier
    state = await iterm2.MainMenu.async_get_menu_item_state(connection, identifier)
    if not state.checked:
        try:
            await iterm2.MainMenu.async_select_menu_item(connection, identifier)
        except iterm2.MenuItemException:
            # Disabled while the development build isn't the active app.
            return False
        state = await iterm2.MainMenu.async_get_menu_item_state(connection, identifier)
    return state.checked


async def run_case(label, server, register):
    await register()
    await asyncio.sleep(SERVER_DELAY)
    await server.start()
    try:
        await asyncio.wait_for(server.fetched.wait(), WAIT_FOR_FETCH)
        print(f"PASS  {label}")
        return True
    except asyncio.TimeoutError:
        print(f"FAIL  {label}: no fetch within {WAIT_FOR_FETCH}s of the server starting")
        return False
    finally:
        await server.stop()


async def main(connection):
    print(f"iterm2 module {iterm2.__version__} from {iterm2.__file__}")
    app = await iterm2.async_get_app(connection)
    if app.current_terminal_window is None:
        await iterm2.Window.async_create(connection)
    if not await show_toolbelt(connection):
        print("Could not show the toolbelt. Show it in the development build's "
              "front window (View > Toolbelt > Show Toolbelt) and run this again.")
        sys.exit(2)

    server = Server(free_port())
    url = f"http://127.0.0.1:{server.port}/"

    async def register():
        await iterm2.async_register_web_view_tool(
            connection, NAME, IDENTIFIER, True, url)

    results = [
        # The port is new, so this registers a new URL and builds a new web view.
        await run_case("first registration before the server is up", server, register),
        # Same name and URL: the existing web view reloads.
        await run_case("repeat registration before the server is up", server, register),
    ]

    failures = results.count(False)
    print(f"\n{len(results) - failures} passed, {failures} failed")
    if failures:
        sys.exit(1)


iterm2.run_until_complete(main)
