"""Provides access to application-level structures.

This module is the starting point for getting access to windows and other
application-global data.
"""

from __future__ import annotations

import asyncio
import base64
import json
from collections.abc import Generator, Iterable, Mapping
from typing import TYPE_CHECKING, Any

from . import api_pb2
from . import tmux as _tmux
from . import window as _window
from .broadcast import BroadcastDomain
from .capabilities import (
    check_supports_apply_layout,
    check_supports_apply_layout_new_session,
    check_supports_move_session,
    check_supports_move_session_beside,
)
from .connection import add_disconnect_callback
from .notifications import (
    async_subscribe_to_broadcast_domains_change_notification,
    async_subscribe_to_focus_change_notification,
    async_subscribe_to_layout_change_notification,
    async_subscribe_to_new_session_notification,
    async_subscribe_to_terminate_session_notification,
)
from .rpc import (
    ACTIVATE_IGNORING_OTHER_APPS,
    ACTIVATE_RAISE_ALL_WINDOWS,
    RPCException,
    async_activate,
    async_get_broadcast_domains,
    async_get_focus_info,
    async_list_sessions,
    async_variable,
)
from .rpc import async_invoke_function as _rpc_async_invoke_function
from .session import Session
from .tab import NavigationDirection, Tab
from .util import invocation_string

# CreateWindowException is re-exported for backward compatibility. It was
# moved to the window submodule, and is a public API.
from .window import CreateWindowException, Window  # noqa: F401

if TYPE_CHECKING:
    from collections.abc import Iterable

    from .connection import Connection
    from .notifications import NotificationToken


async def async_get_app(
    connection: Connection, create_if_needed: bool = True
) -> App | None:
    """Returns the app singleton, creating it if needed.

    :param connection: The connection to iTerm2.
    :param create_if_needed: If `True`, create the global :class:`App` instance
      if one does not already exists. If `False`, do not create it.

    :returns: The global :class:`App` instance. If `create_if_needed` is False
      this may return `None` if no such instance exists."""
    if App.instance is None:
        if create_if_needed:
            App.instance = await App.async_construct(connection)
            add_disconnect_callback(invalidate_app)
    else:
        await App.instance.async_refresh()
    return App.instance


def invalidate_app() -> None:
    App.instance = None


def _node_has_new_session(node: Mapping[str, Any]) -> bool:
    if not isinstance(node, dict):
        return False
    if "new_session" in node:
        return True
    return any(_node_has_new_session(child) for child in node.get("children", []))


def _spec_has_new_session(spec: dict[str, Any]) -> bool:
    """True if any node in the spec's tab layouts is a new_session leaf.
    Used to gate the capability check so existing callers that only
    reshape live sessions don't need a newer iTerm2."""
    if not isinstance(spec, dict):
        return False
    return any(_node_has_new_session(tab.get("root")) for tab in spec.get("tabs", []))


async def _async_get_app_as_delegate(connection: Connection) -> App:
    app = await async_get_app(connection)
    if app is None:
        # Unreachable: async_get_app creates the app when create_if_needed is
        # True, which is the default.
        raise RuntimeError("Unable to create the App instance")
    return app


# See note in tmux.async_get_tmux_connections()
_tmux.gDELEGATE_FACTORY = _async_get_app_as_delegate
_window.gDELEGATE_FACTORY = _async_get_app_as_delegate


# pylint: disable=too-many-public-methods
class App(Session.Delegate, Tab.Delegate, _tmux.Delegate, Window.Delegate):
    """Represents the application.

    Stores and provides access to app-global state. Holds a collection of
    terminal windows and provides utilities for them.

    This object keeps itself up to date by getting notifications when sessions,
    tabs, or windows change.
    """

    instance: App | None = None

    @staticmethod
    async def async_construct(connection: Connection) -> App:
        """Don't use this directly. Use :func:`async_get_app()`.

        Use this to construct a new hierarchy instead of __init__.
        This exists only because __init__ can't be async.
        """
        response = await async_list_sessions(connection)
        list_sessions_response = response.list_sessions_response
        windows = App._windows_from_list_sessions_response(
            connection, list_sessions_response
        )
        buried_sessions = App._buried_sessions_from_list_sessions_response(
            connection, list_sessions_response
        )
        app = App(connection, windows, buried_sessions)
        Session.delegate = app
        Tab.delegate = app
        Window.delegate = app
        _tmux.gDELEGATE = app

        # pylint: disable=protected-access
        await app._async_listen()
        # pylint: enable=protected-access
        await app.async_refresh_focus()
        await app.async_refresh_broadcast_domains()
        return app

    def __init__(
        self,
        connection: Connection,
        windows: list[Window],
        buried_sessions: list[Session],
    ) -> None:
        """Do not call this directly. Use App.construct() instead."""
        self.connection: Connection = connection
        self.__terminal_windows = windows
        self.__buried_sessions = buried_sessions
        self.tokens: list[NotificationToken] = []
        self.__broadcast_domains: list[BroadcastDomain] = []

        # None in these fields means unknown. Notifications will update them.
        self.app_active: bool | None = None
        self.current_terminal_window_id: str | None = None

        # Guards against unbounded recursion in async_refresh. A focus
        # notification that references a tab or session absent from the current
        # layout (for example an empty window) asks _async_focus_change to
        # reconcile by refreshing; if that happens while a refresh is already in
        # flight, another refresh would fetch the same inconsistent state and
        # recurse forever.
        self._refreshing = False
        # The task running the refresh in flight, and an event set when it
        # finishes, so a refresh from another task can wait for it.
        self._refresh_task: asyncio.Task[Any] | None = None
        self._refresh_finished: asyncio.Event | None = None

    async def async_activate(
        self, raise_all_windows: bool = True, ignoring_other_apps: bool = False
    ) -> None:
        """Activate the app, giving it keyboard focus.

        :param raise_all_windows: Raise all windows if True, or only the key
            window. Defaults to True.
        :param ignoring_other_apps: If True, activate even if the user
            interacts with another app after the call.
        """
        opts: list[int] = []
        if raise_all_windows:
            opts.append(ACTIVATE_RAISE_ALL_WINDOWS)
        if ignoring_other_apps:
            opts.append(ACTIVATE_IGNORING_OTHER_APPS)
        await async_activate(
            self.connection, False, False, False, activate_app_opts=opts
        )

    @staticmethod
    def _windows_from_list_sessions_response(
        connection: Connection, response: api_pb2.ListSessionsResponse
    ) -> list[Window]:
        return [
            w
            for w in [
                Window.create_from_proto(connection, window)
                for window in response.windows
            ]
            if w is not None
        ]

    @staticmethod
    def _buried_sessions_from_list_sessions_response(
        connection: Connection, response: api_pb2.ListSessionsResponse
    ):
        """
        Create a list of Session objects representing buried sessions from a
        protobuf.
        """
        sessions = (
            Session(connection, None, summary) for summary in response.buried_sessions
        )
        return list(sessions)

    def pretty_str(self) -> str:
        """Returns the hierarchy as a human-readable string"""
        session = ""
        for window in self.terminal_windows:
            if session:
                session += "\n"
            session += window.pretty_str(indent="")
        return session

    def _search_for_session_id(self, session_id: str, include_buried: bool):
        if session_id == "active":
            return Session.active_proxy(self.connection)
        if session_id == "all":
            return Session.all_proxy(self.connection)

        for window in self.terminal_windows:
            for tab in window.tabs:
                sessions = tab.all_sessions
                for session in sessions:
                    if session.session_id == session_id:
                        return session
        if include_buried:
            for session in self.__buried_sessions:
                if session.session_id == session_id:
                    return session
        return None

    def _search_for_tab_id(self, tab_id: str):
        for window in self.terminal_windows:
            for tab in window.tabs:
                if tab_id == tab.tab_id:
                    return tab
        return None

    def _search_for_window_id(self, window_id: str):
        for window in self.terminal_windows:
            if window_id == window.window_id:
                return window
        return None

    async def async_refresh_focus(self) -> None:
        """Updates state about which objects have focus."""
        focus_info = await async_get_focus_info(self.connection)
        for notif in focus_info.focus_response.notifications:
            await self._async_focus_change(self.connection, notif)

    async def async_refresh_broadcast_domains(self) -> None:
        """
        Reload the list of broadcast domains.
        """
        response = await async_get_broadcast_domains(self.connection)
        self._set_broadcast_domains(
            response.get_broadcast_domains_response.broadcast_domains
        )

    def get_session_by_id(
        self, session_id: str | None, include_buried: bool = True
    ) -> Session | None:
        """Finds a session exactly matching the passed-in id.

        Note: the behavior of this method changed in version 2.3. Earlier
        versions never returned buried sessions.

        :param session_id: The session ID to search for.
        :param include_buried: OK to return buried sessions?

        :returns: A :class:`Session` or `None`.
        """
        if session_id is None:
            return None
        return self._search_for_session_id(session_id, include_buried)

    def get_tab_by_id(self, tab_id: str) -> Tab | None:
        """Finds a tab exactly matching the passed-in id.

        :param tab_id: The tab ID to search for.

        :returns: A :class:`Tab` or `None`.
        """
        return self._search_for_tab_id(tab_id)

    def get_window_by_id(self, window_id: str) -> Window | None:
        """Finds a window exactly matching the passed-in id.

        :param window_id: The window ID to search for.

        :returns: A :class:`Window` or `None`.
        """
        return self._search_for_window_id(window_id)

    def get_window_for_tab(self, tab_id: str) -> Window | None:
        """Finds the window that contains the passed-in tab id.

        :param tab_id: The tab ID to search for.

        :returns: A :class:`Window` or `None`.
        """
        return self._search_for_window_with_tab(tab_id)

    def _search_for_window_with_tab(self, tab_id: str) -> Window | None:
        for window in self.terminal_windows:
            for tab in window.tabs:
                if tab.tab_id == tab_id:
                    return window
        return None

    async def async_refresh(
        self, _connection: Connection | None = None, _sub_notif: Any = None
    ) -> None:
        """Reloads the hierarchy.

        Note that this calls :meth:`async_refresh_focus`.

        Note: Do not use the _connection argument. It is only there to satisfy
        the expected interface for a notification callback. This is often
        called directly with the parameter unset.

        You generally don't need to call this explicitly because App keeps its
        state fresh by receiving notifications. One exception is if you need
        the REPL to pick up changes to the state, since it doesn't receive
        notifications at the Python prompt.
        """
        while self._refreshing:
            if self._refresh_task is asyncio.current_task():
                # Already refreshing. A nested refresh is triggered when focus
                # info references a tab or session that isn't present in the
                # layout we just fetched (e.g. an empty window). Re-fetching
                # would return the same inconsistent state and recurse without
                # bound, so stop here.
                return None
            # Another task is refreshing, for example because a focus
            # notification named a session this App had not seen. That refresh
            # may have fetched the layout before the caller's change, so wait
            # for it and then fetch again.
            assert self._refresh_finished is not None
            await self._refresh_finished.wait()
        self._refreshing = True
        self._refresh_task = asyncio.current_task()
        self._refresh_finished = asyncio.Event()
        try:
            layout = await async_list_sessions(self.connection)
            return await self._async_handle_layout_change(self.connection, layout)
        finally:
            self._refreshing = False
            self._refresh_task = None
            self._refresh_finished.set()

    # pylint: disable=too-many-locals
    async def _async_handle_layout_change(
        self, _connection: Connection | None, layout: Any
    ) -> None:
        """Layout change notification handler. Also called by async_refresh.

        Note: Do not use the connection argument. It is only there to satisfy
        the expected interface for a notification callback. This is often
        called directly with the parameter unset.
        """
        list_sessions_response = layout.list_sessions_response
        new_windows = App._windows_from_list_sessions_response(
            self.connection, list_sessions_response
        )

        def all_sessions(windows: Iterable[Window]) -> Generator[Session, None, None]:
            for window in windows:
                for tab in window.tabs:
                    yield from tab.all_sessions

        old_sessions = list(all_sessions(self.terminal_windows))

        windows: list[Window] = []
        new_ids: list[str] = []
        for new_window in new_windows:
            for new_tab in new_window.tabs:
                for new_session in new_tab.all_sessions:
                    # Update existing sessions
                    old = self.get_session_by_id(new_session.session_id)
                    if old is not None:
                        # Upgrade the old session's state
                        old.update_from(new_session)
                        # Replace references to the new session in the new tab
                        # with the old session
                        new_tab.update_session(old)
                # Update existing tabs
                old_tab = self.get_tab_by_id(new_tab.tab_id)
                if old_tab is not None:
                    # Upgrade the old tab's state. This copies the root over.
                    # The new tab has references to old sessions, so it's ok.
                    # The only problem is that splitters are left in the old
                    # state.
                    old_tab.update_from(new_tab)
                    # Replace the reference in the new window to the old tab.
                    new_window.update_tab(old_tab)
            # Update existing windows.
            if new_window.window_id not in new_ids:
                new_ids.append(new_window.window_id)
                old_window = self.get_window_by_id(new_window.window_id)
                if old_window is not None:
                    old_window.update_from(new_window)
                    windows.append(old_window)
                else:
                    windows.append(new_window)

        new_sessions = list(all_sessions(self.terminal_windows))

        def find_session(id_wanted: str, sessions: Iterable[Session]):
            """Finds a session by ID."""
            for session in sessions:
                if session.session_id == id_wanted:
                    return session
            return None

        def get_buried_session(session_summary: api_pb2.SessionSummary):
            """
            Takes a session summary and returns an existing Session if one
            exists, or else creates a new one.
            """
            value = find_session(session_summary.unique_identifier, new_sessions)
            if value is None:
                value = find_session(session_summary.unique_identifier, old_sessions)
            if value is None:
                value = Session(self.connection, None, session_summary)
            return value

        self.__buried_sessions = list(
            map(get_buried_session, list_sessions_response.buried_sessions)
        )
        self.__terminal_windows = windows
        await self.async_refresh_focus()

    # pylint: enable=too-many-locals

    async def _async_focus_change(
        self, _connection: Connection, sub_notif: api_pb2.FocusChangedNotification
    ):
        """Updates the record of what is in focus."""
        if sub_notif.HasField("application_active"):
            self.app_active = sub_notif.application_active
        elif sub_notif.HasField("window"):
            # Ignore window resigned key notifications because we track the
            # current terminal.
            # pylint: disable=no-member
            if (
                sub_notif.window.window_status
                != api_pb2.FocusChangedNotification.Window.WindowStatus.Value(
                    "TERMINAL_WINDOW_RESIGNED_KEY"
                )
            ):
                self.current_terminal_window_id = sub_notif.window.window_id
        elif sub_notif.HasField("selected_tab"):
            window = self.get_window_for_tab(sub_notif.selected_tab)
            if window is None:
                await self.async_refresh()
            else:
                window.selected_tab_id = sub_notif.selected_tab
        elif sub_notif.HasField("session"):
            session = self.get_session_by_id(sub_notif.session)
            window, tab = self.get_tab_and_window_for_session(session)
            if tab is None:
                await self.async_refresh()
            else:
                tab.active_session_id = sub_notif.session

    async def _async_broadcast_domains_change(
        self,
        _connection: Connection,
        sub_notif: api_pb2.Notification,
    ):
        """Updates the current set of broadcast domains."""
        self._set_broadcast_domains(
            sub_notif.broadcast_domains_changed.broadcast_domains
        )

    def _set_broadcast_domains(
        self, broadcast_domains: Iterable[api_pb2.BroadcastDomain]
    ):
        self.__broadcast_domains = self.parse_broadcast_domains(broadcast_domains)

    def parse_broadcast_domains(
        self, list_of_broadcast_domain_protos: Iterable[api_pb2.BroadcastDomain]
    ) -> list[BroadcastDomain]:
        """
        Converts a list of broadcast domain protobufs into a list of
        :class:`BroadcastDomain` objects.

        :param list_of_broadcast_domain_protos: A list of `BroadcastDomain`
            protos.
        :returns: A list of :class:`BroadcastDomain` objects.
        """
        domain_list: list[BroadcastDomain] = []

        # Using the loop iterator in a lambda doesn't work because all the
        # lambdas get the same (last) value of sid. Instead, we do this based
        # on https://stackoverflow.com/questions/12423614.
        def session_lookup_callable(session_id: str | None = None):
            def inner():
                return self.get_session_by_id(session_id)

            return inner

        for broadcast_domain_proto in list_of_broadcast_domain_protos:
            domain = BroadcastDomain()
            for sid in broadcast_domain_proto.session_ids:
                session = self.get_session_by_id(sid)
                if session:
                    domain.add_session(session)
                else:
                    domain.add_unresolved(session_lookup_callable(sid))
            domain_list.append(domain)
        return domain_list

    @property
    def current_window(self) -> Window | None:
        """Gets the topmost terminal window.

        The current terminal window is the window that receives keyboard input
        when iTerm2 is the active application.

        :returns: A :class:`Window` or `None`.
        """
        if self.current_terminal_window_id is None:
            return None
        return self.get_window_by_id(self.current_terminal_window_id)

    @property
    def current_terminal_window(self) -> Window | None:
        """Deprecated in favor of current_window."""
        return self.current_window

    @property
    def windows(self) -> list[Window]:
        """Returns a list of all terminal windows.

        :returns: A list of :class:`Window`
        """
        return self.__terminal_windows

    @property
    def terminal_windows(self) -> list[Window]:
        """Deprecated in favor of `windows`"""
        return self.windows

    @property
    def buried_sessions(self) -> list[Session]:
        """Returns a list of buried sessions.

        :returns: A list of buried :class:`Session` objects.
        """
        return self.__buried_sessions

    @property
    def broadcast_domains(self) -> list[BroadcastDomain]:
        """Returns the current broadcast domains.

        .. seealso::
            * Example ":ref:`targeted_input_example`"
            * Example ":ref:`enable_broadcasting_example`"
        """
        return self.__broadcast_domains

    def get_tab_and_window_for_session(
        self, session: Session | None
    ) -> tuple[None, None] | tuple[Window, Tab]:
        """
        Deprecated because the name is wrong for the order of return
        arguments.
        """
        if session is None:
            return None, None
        return self.get_window_and_tab_for_session(session)

    def get_window_and_tab_for_session(
        self, session: Session
    ) -> tuple[None, None] | tuple[Window, Tab]:
        """Finds the tab and window that own a session.

        :param session: The session whose tab and window you wish to find.

        :returns: A tuple of (:class:`Window`, :class:`Tab`), or (`None`,
            `None`) if the session was not found.
        """
        for window in self.terminal_windows:
            for tab in window.tabs:
                if session in tab.all_sessions:
                    return window, tab
        return None, None

    async def async_move_session(
        self,
        session: Session,
        destination: Session,
        split_vertically: bool,
        before: bool,
    ) -> None:
        """
        Move a session to be a split pane by splitting another existing session.

        Deprecated: use :meth:`async_move_session_beside` instead. For a
        horizontal split, `before` works backwards: `True` places `session`
        below `destination` and `False` places it above. This behavior is
        kept so that existing scripts continue to work.

        :param split_vertically: If `True`, split the destination session vertically.
        :param before: For a vertical split, if `True`, place `session` left of
            `destination`. For a horizontal split, if `True`, place `session`
            below `destination`.
        """
        check_supports_move_session(self.connection)
        await async_invoke_function(
            self.connection,
            f"iterm2.move_session(session: {json.dumps(session.session_id)}, destination: {json.dumps(destination.session_id)}, vertical: {json.dumps(split_vertically)}, before: {json.dumps(before)})",
        )

    async def async_move_session_beside(
        self,
        session: Session,
        destination: Session,
        side: NavigationDirection,
    ) -> None:
        """
        Move a session to be a split pane by splitting another existing session.

        :param session: The session to move.
        :param destination: The session to split.
        :param side: Where to place `session` relative to `destination`. For
            example, `NavigationDirection.ABOVE` puts `session` above
            `destination`.

        :throws: :class:`~iterm2.capabilities.AppVersionTooOld` if the app
            does not support this method.
        :throws: :class:`~iterm2.rpc.RPCException` if the move fails.
        """
        check_supports_move_session_beside(self.connection)
        await async_invoke_function(
            self.connection,
            f"iterm2.move_session_beside(session: {json.dumps(session.session_id)}, destination: {json.dumps(destination.session_id)}, side: {json.dumps(side.value)})",
        )

    async def async_apply_layout(self, spec: dict[str, Any]) -> None:
        """
        Apply a target layout to one or more tabs.

        Supports reshaping existing tabs (including swapping panes and
        rearranging the split tree) and moving sessions across tabs and
        windows.

        Validation runs in two phases: a structural pre-check before any
        mutation (rejects malformed specs without side effects), then
        per-tab mutations. If a per-tab mutation fails partway through
        the plan, the transaction aborts and the error propagates to
        the caller; the parts already mutated remain mutated (there is
        no rollback). The structural pre-check makes mid-plan failures
        rare in practice, but callers should not assume the API is
        all-or-nothing in the face of unexpected errors.

        :param spec: A dictionary describing the target state. Schema:

            ::

                {
                    "tabs": [
                        {"tab_id": "<guid>", "root": <node>},  # reshape
                    ],
                    "close_sessions": ["<guid>", ...],     # explicit closes
                    "close_tabs":     ["<guid>", ...],
                    "close_windows":  ["<guid>", ...],
                }

            A ``<node>`` is one of:

            - ``{"session_id": "<guid>"}`` — leaf referring to a live
              session.
            - ``{"new_session": {"profile": "<profile-guid>",
              "command": "<optional>"}}`` — leaf that creates a brand-new
              session with the named profile (and optional command
              override) in place. If given, ``command`` runs in a login
              shell (your PATH, aliases, and dotfiles are sourced), as if
              you had typed it. The new pane is sized to its even share
              of its container; you cannot specify a size. It honors the
              profile's working-directory setting: Home and Custom
              Directory behave as configured, and "Reuse previous
              session's directory" inherits from an existing pane in the
              destination tab (so it lands where a hand-made split would).
              Requires iTerm2 new enough to advertise the capability (see
              :func:`iterm2.capabilities.supports_apply_layout_new_session`).
            - ``{"vertical": True, "children": [<node>, <node>, ...]}``
              — splitter with at least 2 children.

            Validation rules enforced server-side:

            - Splitters must have at least 2 children.
            - Same-orientation nesting (V inside V, H inside H) is
              rejected — flatten yourself.
            - Every session GUID that appears in the spec may appear
              at most once.
            - Every tab affected by a session move must be listed in
              ``tabs`` (or its sessions accounted for via
              ``close_sessions`` / ``close_tabs``).
            - Every ``new_session`` profile GUID must name a real
              profile.
            - tmux integration tabs are not supported.

            **Limitations:** ``new_session`` leaves create sessions in
            existing tabs only. The ``new_tabs`` and ``new_windows``
            fields are not supported; use
            :meth:`~iterm2.window.Window.async_create_tab` /
            :meth:`~iterm2.window.Window.async_create` to make new tabs
            and windows, then reshape them with apply_layout.

        :throws: :class:`~iterm2.rpc.RPCException` on validation
            failure or execution error. The error message includes a
            tree-path indicating the offending node.

        Example: replace a tab's single session with a 3-pane layout,
        keeping the existing session on the left and creating two new
        ones on the right, in one call.

        .. code-block:: python

            session = tab.sessions[0]
            profile = await session.async_get_profile()
            guid = profile.guid
            spec = {
                "tabs": [
                    {
                        "tab_id": tab.tab_id,
                        "root": {
                            "vertical": True,  # left | right
                            "children": [
                                {"session_id": session.session_id},
                                {
                                    "vertical": False,  # top / bottom
                                    "children": [
                                        {"new_session": {"profile": guid,
                                                         "command": "htop"}},
                                        {"new_session": {"profile": guid}},
                                    ],
                                },
                            ],
                        },
                    },
                ],
            }
            await app.async_apply_layout(spec)
        """
        check_supports_apply_layout(self.connection)
        if _spec_has_new_session(spec):
            check_supports_apply_layout_new_session(self.connection)
        # The spec is sent as base64 because iTerm2's expression parser does
        # not decode \" inside string literals, and a JSON spec almost always
        # contains quoted strings.
        spec_b64 = base64.b64encode(json.dumps(spec).encode("utf-8")).decode("ascii")
        await async_invoke_function(
            self.connection,
            invocation_string("iterm2.apply_layout", {"spec_json_b64": spec_b64}),
        )

    async def _async_listen(self):
        """
        Subscribe to various notifications that keep this object's state
        current.
        """
        connection = self.connection
        self.tokens.append(
            await async_subscribe_to_new_session_notification(
                connection, self.async_refresh
            )
        )
        self.tokens.append(
            await async_subscribe_to_terminate_session_notification(
                connection, self.async_refresh
            )
        )
        self.tokens.append(
            await async_subscribe_to_layout_change_notification(
                connection, self._async_handle_layout_change
            )
        )
        self.tokens.append(
            await async_subscribe_to_focus_change_notification(
                connection, self._async_focus_change
            )
        )
        self.tokens.append(
            await async_subscribe_to_broadcast_domains_change_notification(
                connection, self._async_broadcast_domains_change
            )
        )

    async def async_set_variable(self, name: str, value: Any) -> None:
        """
        Sets a user-defined variable in the application.

        See the Scripting Fundamentals documentation for more information on
        user-defined variables.

        :param name: The variable's name. Must begin with `user.`.
        :param value: The new value to assign.

        :throws: :class:`RPCException` if something goes wrong.
        """
        result = await async_variable(self.connection, sets=[(name, json.dumps(value))])
        status = result.variable_response.status
        # pylint: disable=no-member
        if status != api_pb2.VariableResponse.Status.Value("OK"):
            raise RPCException(api_pb2.VariableResponse.Status.Name(status))

    async def async_get_theme(self) -> list[str]:
        """
        Gets attributes the current theme.

        The automatic and minimal themes will always include "dark" or "light".

        On macOS 10.14, the light or dark attribute may be inferred from the
        system setting.

        :returns: A list of one or more strings from the set: light, dark,
            automatic, minimal, highContrast.
        """
        value = await self.async_get_variable("effectiveTheme")
        return value.split(" ")

    async def async_get_variable(self, name: str) -> Any:
        """
        Fetches the value of a variable from the global context.

        See `Scripting Fundamentals
        <https://iterm2.com/documentation-scripting-fundamentals.html>`_ for
        details on variables.

        :param name: The variable's name.

        :returns: The variable's value or empty string if it is undefined.

        :throws: :class:`RPCException` if something goes wrong.
        """
        result = await async_variable(self.connection, gets=[name])
        status = result.variable_response.status
        # pylint: disable=no-member
        if status != api_pb2.VariableResponse.Status.Value("OK"):
            raise RPCException(api_pb2.VariableResponse.Status.Name(status))
        return json.loads(result.variable_response.values[0])

    # Session.Delegate

    def session_delegate_get_tab(self, session: Session) -> Tab | None:
        # pylint: disable=unused-variable
        _, tab_for_session = self.get_window_and_tab_for_session(session)
        return tab_for_session

    def session_delegate_get_window(self, session: Session) -> Window | None:
        # pylint: disable=unused-variable
        window_for_session, _ = self.get_window_and_tab_for_session(session)
        return window_for_session

    async def session_delegate_create_session(self, session_id: str) -> Session | None:
        await self.async_refresh()
        return self.get_session_by_id(session_id)

    # Tab.Delegate

    def tab_delegate_get_window(self, tab: Tab) -> Window | None:
        return self.get_window_for_tab(tab.tab_id)

    async def tab_delegate_get_window_by_id(self, window_id: str) -> Window | None:
        await self.async_refresh()
        return self.get_window_by_id(window_id)

    # Window Delegate
    async def window_delegate_get_window_with_session_id(
        self, session_id: str
    ) -> Window | None:
        await self.async_refresh()
        session = self.get_session_by_id(session_id)
        if session is None:
            return None
        window, _tab = self.get_tab_and_window_for_session(session)
        return window

    async def window_delegate_get_tab_by_id(self, tab_id: str) -> Tab | None:
        await self.async_refresh()
        return self.get_tab_by_id(tab_id)

    async def window_delegate_get_tab_with_session_id(
        self, session_id: str
    ) -> Tab | None:
        await self.async_refresh()
        session = self.get_session_by_id(session_id)
        if not session:
            return None
        _window, tab = self.get_tab_and_window_for_session(session)
        return tab

    # tmux.Delegate

    async def tmux_delegate_async_get_window_for_tab_id(
        self, tab_id: str
    ) -> Window | None:
        await self.async_refresh()
        return self.get_window_for_tab(tab_id)

    def tmux_delegate_get_session_by_id(self, session_id: str) -> Session | None:
        return self.get_session_by_id(session_id)

    def tmux_delegate_get_connection(self) -> Connection:
        return self.connection


async def async_get_variable(connection: Connection, name: str) -> Any:
    """
    Fetches the value of a variable from the global context.

    See `Scripting Fundamentals
    <https://iterm2.com/documentation-scripting-fundamentals.html>`_
    for details on variables.

    :param name: The variable's name.

    :returns: The variable's value or empty string if it is undefined.

    :throws: :class:`RPCException` if something goes wrong.
    """
    result = await async_variable(connection, gets=[name])
    status = result.variable_response.status
    # pylint: disable=no-member
    if status != api_pb2.VariableResponse.Status.Value("OK"):
        raise RPCException(api_pb2.VariableResponse.Status.Name(status))
    return json.loads(result.variable_response.values[0])


async def async_invoke_function(
    connection: Connection, invocation: str, timeout: float = -1
) -> Any:
    """
    Invoke an RPC. Could be a registered function by this or another script of
    a built-in function.

    This invokes the RPC in the global application context. Note that most
    user-defined RPCs expect to be invoked in the context of a session. Default
    variables will be pulled from that scope. If you call a function from the
    wrong context it may fail because its defaults will not be set properly.

    :param invocation: A function invocation string.
    :param timeout: Max number of secondsto wait. Negative values mean to use
        the system default timeout.

    :returns: The result of the invocation if successful.

    :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
    """
    response = await _rpc_async_invoke_function(connection, invocation, timeout=timeout)
    which = response.invoke_function_response.WhichOneof("disposition")
    if which == "error":
        # pylint: disable=no-member
        if (
            response.invoke_function_response.error.status
            == api_pb2.InvokeFunctionResponse.Status.Value("TIMEOUT")
        ):
            raise RPCException("Timeout")
        raise RPCException(
            "{}: {}".format(
                api_pb2.InvokeFunctionResponse.Status.Name(
                    response.invoke_function_response.error.status
                ),
                response.invoke_function_response.error.error_reason,
            )
        )
    return json.loads(response.invoke_function_response.success.json_result)
