"""Provides classes for interacting with iTerm2 sessions."""

from __future__ import annotations

import abc
import json
import math
from collections.abc import Sequence
from typing import TYPE_CHECKING, Any

from . import api_pb2
from .capabilities import (
    check_supports_add_annotation,
    check_supports_browser_scripting,
    check_supports_coprocesses,
    check_supports_floating_panes,
    check_supports_load_url,
    check_supports_move_session_to_tab_or_window,
    check_supports_profile_guid,
    check_supports_screenshot,
    check_supports_session_note,
    supports_multiple_set_profile_properties,
)
from .profile import Profile
from .rpc import (
    RPCException,
    async_activate,
    async_close,
    async_get_profile,
    async_get_property,
    async_get_screen_contents,
    async_get_selection,
    async_inject,
    async_invoke_function,
    async_invoke_method,
    async_restart_session,
    async_screenshot,
    async_send_text,
    async_set_profile_properties_json,
    async_set_profile_property_json,
    async_set_property,
    async_set_selection,
    async_split_pane,
    async_variable,
)
from .screen import ScreenContents, ScreenStreamer
from .selection import Selection, SelectionMode, SubSelection
from .util import (
    CoordRange,
    Frame,
    Point,
    Range,
    Size,
    WindowedCoordRange,
    frame_str,
    invocation_string,
    size_str,
)

if TYPE_CHECKING:
    from .connection import Connection
    from .profile import LocalWriteOnlyProfile
    from .screen import LineContents
    from .tab import Tab
    from .window import Window


# pylint: disable=too-many-lines
# pylint: disable=too-many-public-methods

# How long a call that may ask the user for permission waits by default. The
# prompt doesn't time out, and the usual 30 seconds is too short for a user who
# reads it before answering.
PROMPTING_CALL_DEFAULT_TIMEOUT = 600.0


def _prompting_call_timeout(timeout: float | None) -> float:
    if timeout is None:
        return PROMPTING_CALL_DEFAULT_TIMEOUT
    return timeout


class SplitPaneException(Exception):
    """Something went wrong when trying to split a pane."""


class Splitter:
    """
    A container of split pane sessions where the dividers are all aligned the
    same way.
    """

    def __init__(self, vertical: bool = False) -> None:
        """
        :param vertical: bool. If true, the divider is vertical, else
            horizontal.
        """
        self.__vertical = vertical
        # Elements are either Splitter or Session
        self.__children: list[Splitter | Session] = []

    @staticmethod
    def from_node(node: api_pb2.SplitTreeNode, connection: Connection) -> Splitter:
        """Creates a new Splitter from a node.

        :param node: :class:`iterm2.api_pb2.SplitTreeNode`
        :param connection: :class:`~iterm2.connection.Connection`

        :returns: A new Splitter.
        """
        splitter = Splitter(node.vertical)
        for link in node.links:
            if link.HasField("session"):
                session = Session(connection, link)
                splitter.add_child(session)
            else:
                subsplit = Splitter.from_node(link.node, connection)
                splitter.add_child(subsplit)
        return splitter

    @property
    def vertical(self) -> bool:
        """Are the dividers in this splitter vertical?"""
        return self.__vertical

    def add_child(self, child: Splitter | Session) -> None:
        """
        Adds one or more new sessions to a splitter.

        child: A Session or a Splitter.
        """
        self.__children.append(child)

    @property
    def children(self) -> list[Splitter | Session]:
        """
        :returns: This splitter's children. A list of :class:`Session` or
            :class:`Splitter` objects.
        """
        return self.__children

    @property
    def sessions(self) -> list[Session]:
        """
        :returns: All sessions in this splitter and all nested splitters. A
            list of :class:`Session` objects.
        """
        result: list[Session] = []
        for child in self.__children:
            if isinstance(child, Session):
                result.append(child)
            else:
                result.extend(child.sessions)
        return result

    def pretty_str(self, indent: str = "") -> str:
        """
        :returns: A string describing this splitter. Has newlines.
        """
        string_value = indent + "Splitter %s\n" % ("|" if self.vertical else "-")
        for child in self.__children:
            string_value += child.pretty_str("  " + indent)
        return string_value

    def update_session(self, session: Session) -> bool:
        """
        Finds a session with the same ID as session. If it exists, replace the
            reference with session.

        :returns: True if the update occurred.
        """
        for i, child in enumerate(self.__children):
            if isinstance(child, Session) and child.session_id == session.session_id:
                self.__children[i] = session
                return True
            if isinstance(child, Splitter) and child.update_session(session):
                return True
        return False

    def to_protobuf(self) -> api_pb2.SplitTreeNode:
        """Returns the protobuf representation."""
        node = api_pb2.SplitTreeNode()
        node.vertical = self.vertical

        # pylint: disable=no-member
        def make_link(obj: Splitter | Session) -> api_pb2.SplitTreeNode.SplitTreeLink:
            link = api_pb2.SplitTreeNode.SplitTreeLink()
            if isinstance(obj, Session):
                link.session.CopyFrom(obj.to_session_summary_protobuf())
            else:
                link.node.CopyFrom(obj.to_protobuf())
            return link

        links = list(map(make_link, self.children))
        node.links.extend(links)
        return node


class SessionLineInfo:
    """Describes a session's geometry."""

    def __init__(self, line_info: Sequence[int]) -> None:
        self.__line_info = line_info

    @property
    def mutable_area_height(self) -> int:
        """Returns the height of the mutable area of the session."""
        return self.__line_info[0]

    @property
    def scrollback_buffer_height(self) -> int:
        """Returns the height of the immutable area of the session."""
        return self.__line_info[1]

    @property
    def overflow(self) -> int:
        """
        Returns the number of lines lost to overflow. These lines were
        removed after scrollback history became full."""
        return self.__line_info[2]

    @property
    def first_visible_line_number(self) -> int:
        """
        Returns the line number of the first line currently displayed
        onscreen. Changes when the user scrolls."""
        return self.__line_info[3]


class SessionNote:
    """Describes a session's floating Session Note."""

    def __init__(self, text: str, visible: bool, collapsed: bool) -> None:
        self.__text = text
        self.__visible = visible
        self.__collapsed = collapsed

    @property
    def text(self) -> str:
        """The plain-text contents of the note."""
        return self.__text

    @property
    def visible(self) -> bool:
        """Whether the note is currently visible over the terminal."""
        return self.__visible

    @property
    def collapsed(self) -> bool:
        """Whether the note is collapsed to its title bar."""
        return self.__collapsed


def _copy_size(size: Size | api_pb2.Size | None) -> Size | None:
    """Returns a copy of a size so that changing one doesn't change the other."""
    if size is None:
        return None
    return Size(size.width, size.height)


class Session:
    """
    Represents an iTerm2 session.
    """

    class Delegate(abc.ABC):
        """
        Provides callbacks for Session.
        """

        @abc.abstractmethod
        def session_delegate_get_tab(self, session: Session) -> Tab | None:
            """Returns the tab for a session."""
            ...

        @abc.abstractmethod
        def session_delegate_get_window(self, session: Session) -> Window | None:
            """Returns the window for a session."""
            ...

        @abc.abstractmethod
        async def session_delegate_create_session(
            self, session_id: str
        ) -> Session | None:
            """Creates a new Session object given a session ID."""
            ...

    delegate: Delegate | None = None
    frame: api_pb2.Frame | None
    name: str
    buried: bool

    @staticmethod
    def active_proxy(connection: Connection) -> ProxySession:
        """
        Use this to register notifications against the currently active
        session.

        :param connection: The connection to iTerm2.

        :returns: A proxy for the currently active session.
        """
        return ProxySession(connection, "active")

    @staticmethod
    def all_proxy(connection: Connection) -> ProxySession:
        """
        Use this to register notifications against all sessions, including
        those not yet created.

        :param connection: The connection to iTerm2.

        :returns: A proxy for all sessions.
        """
        return ProxySession(connection, "all")

    def __init__(
        self,
        connection: Connection,
        link: api_pb2.SplitTreeNode.SplitTreeLink | None,
        summary: api_pb2.SessionSummary | None = None,
        floating: bool = False,
    ) -> None:
        """
        Do not call this yourself. Use :class:`~iterm2.app.App` instead.

        :param connection: :class:`Connection`
        :param link: :class:`iterm2.api_pb2.SplitTreeNode.SplitTreeLink`
        :param summary: :class:`iterm2.api_pb2.SessionSummary`
        :param floating: If true, `summary` describes a floating pane, with
            its frame and grid size.
        """
        self.connection: Connection = connection
        self.floating: bool = floating
        self.__grid_size: api_pb2.Size | None
        self.__preferred_size: Size | api_pb2.Size | None

        if link is not None:
            self.__session_id = link.session.unique_identifier
            self.frame = link.session.frame
            self.__grid_size = link.session.grid_size
            self.name = link.session.title
            self.buried = False
        elif summary is not None and floating:
            self.__session_id = summary.unique_identifier
            self.frame = summary.frame
            self.__grid_size = summary.grid_size
            self.name = summary.title
            self.buried = False
        elif summary is not None:
            self.__session_id = summary.unique_identifier
            self.name = summary.title
            self.buried = True
            self.__grid_size = None
            self.frame = None
        self.__preferred_size = _copy_size(self.grid_size)
        # True while preferred_size holds a size the script asked for that
        # Tab.async_update_layout() has not applied yet. Otherwise it follows
        # the session's actual size as the layout changes.
        self.__preferred_size_is_pending = False

    def __repr__(self):
        return f"<Session name={self.name} id={self.__session_id}>"

    def to_session_summary_protobuf(self) -> api_pb2.SessionSummary:
        """Returns the protobuf representation."""
        # pylint: disable=no-member
        summary = api_pb2.SessionSummary()
        summary.unique_identifier = self.session_id
        preferred_size = self.preferred_size
        if preferred_size is not None:
            summary.grid_size.width = preferred_size.width
            summary.grid_size.height = preferred_size.height
        return summary

    def update_from(self, session: Session) -> None:
        """Replace internal state with that of another session."""
        self.frame = session.frame
        self.__grid_size = session.grid_size
        if not self.__preferred_size_is_pending:
            # Otherwise a later Tab.async_update_layout() would restore the
            # size this session had before the layout changed, for example
            # before it was split.
            self.__preferred_size = _copy_size(self.__grid_size)
        self.name = session.name
        self.floating = session.floating

    def _preferred_size_was_applied(self) -> None:
        """Called after Tab.async_update_layout() succeeds.

        From now on preferred_size follows the session's actual size again.
        """
        self.__preferred_size_is_pending = False

    def pretty_str(self, indent: str = "") -> str:
        """
        :returns: A string describing the session.
        """
        return (
            f'{indent}Session "{self.name}" '
            f"id={self.__session_id} "
            f"{size_str(self.grid_size)} "
            f"frame={frame_str(self.frame)}\n"
        )

    @property
    def tab(self) -> Tab | None:
        """Returns the containing tab."""
        # Note: App sets get_tab on Session when it's created.
        return Session.get_tab(self)

    @staticmethod
    def get_tab(obj: Session) -> Tab | None:
        """Returns the tab containing a given session.

        Do not call this before creating a :class:`~iterm2.app.App` object.
        """
        if Session.delegate:
            return Session.delegate.session_delegate_get_tab(obj)
        return None

    @staticmethod
    def get_window(obj: Session) -> Window | None:
        """Returns the window containing a given session.

        Do not call this before creating a :class:`~iterm2.app.App` object.
        """
        if Session.delegate:
            return Session.delegate.session_delegate_get_window(obj)
        return None

    @property
    def window(self) -> Window | None:
        """Returns the containing terminal window."""
        return Session.get_window(self)

    @property
    def preferred_size(self) -> Size | api_pb2.Size | None:
        """
        The size in cells to resize to when `Tab.async_update_layout()` is
        called. The size is a :class:`iterm2.util.Size`.

        Unless you have set it and not yet called `Tab.async_update_layout()`,
        this is the session's current size.
        """
        return self.__preferred_size

    @preferred_size.setter
    def preferred_size(self, value: Size) -> None:
        """
        Sets the size in cells to resize to when `Tab.async_update_layout()` is
        called. The size is a :class:`iterm2.util.Size`.
        """
        self.__preferred_size = value
        self.__preferred_size_is_pending = True

    @property
    def session_id(self) -> str:
        """
        :returns: the globally unique identifier for this session.
        """
        return self.__session_id

    async def async_get_screen_contents(self) -> ScreenContents:
        """
        Returns the contents of the mutable area of the screen.

        :returns: A :class:`iterm2.screen.ScreenContents`, containing the
            screen contents.
        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        # pylint: disable=no-member
        result = await async_get_screen_contents(
            self.connection, self.session_id, None, True
        )
        if result.get_buffer_response.status == api_pb2.GetBufferResponse.Status.Value(
            "OK"
        ):
            return ScreenContents(result.get_buffer_response)
        raise RPCException(
            api_pb2.GetBufferResponse.Status.Name(result.get_buffer_response.status)
        )

    async def async_get_contents(
        self, first_line: int, number_of_lines: int
    ) -> list[LineContents]:
        """
        Returns the contents of the session within a given range of lines.

        Use `async_get_line_info` to determine the available line numbers.

        `first_lines` should be at least as large as `(await
        async_get_line_info()).overflow`.

        If it is less, then you won't get as many lines as you asked for.

        To use this reliably, you must call async_get_line_info() and this
        method in a :class:`~iterm2.transaction.Transaction` to ensure the
        session doesn't change between calls. See the example below.

        :param first_line: The first line number to fetch.
        :param number_of_lines: The number of lines to fetch.
        :returns: A list of :class:`iterm2.screen.LineContents`. If some were
            unavailable then a subset is returned.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. code-block:: python
          :caption: Example that prints the first ten lines of `session`.


          async with iterm2.Transaction(connection) as txn:
            li = await session.async_get_line_info()
            lines = await session.async_get_contents(li.overflow, 10)
          print(list(map(lambda line: line.string, lines)))

        """
        coord_range = WindowedCoordRange(
            CoordRange(Point(0, first_line), Point(0, first_line + number_of_lines))
        )

        response = await async_get_screen_contents(
            connection=self.connection,
            session=self.session_id,
            windowed_coord_range=coord_range,
            style=True,
        )
        # pylint: disable=no-member
        if (
            response.get_buffer_response.status
            == api_pb2.GetBufferResponse.Status.Value("OK")
        ):
            contents = ScreenContents(response.get_buffer_response)
            result: list[LineContents] = []
            for i in range(contents.number_of_lines):
                result.append(contents.line(i))
            return result
        raise RPCException(
            api_pb2.GetBufferResponse.Status.Name(response.get_buffer_response.status)
        )

    def get_screen_streamer(self, want_contents: bool = True) -> ScreenStreamer:
        """
        Provides a nice interface for receiving updates to the screen.

        The screen is the mutable part of a session (its last lines, excluding
        scrollback history).

        :param want_contents: If `True`, the screen contents will be provided.
            See :class:`~iterm2.screen.ScreenStreamer` for details.

        :returns: A new screen streamer, suitable for monitoring the contents
            of this session.

        .. code-block:: python
          :caption: Example that calls `do_something()` with screen contents as
              they arrive.

          async with session.get_screen_streamer() as streamer:
            while condition():
              contents = await streamer.async_get()
              do_something(contents)

        """
        return ScreenStreamer(
            self.connection, self.__session_id, want_contents=want_contents
        )

    async def async_send_text(
        self, text: str, suppress_broadcast: bool = False
    ) -> None:
        """
        Send text as though the user had typed it.

        :param text: The text to send.
        :param suppress_broadcast: If `True`, text goes only to the specified
            session even if broadcasting is on.

        .. seealso::
            * Example ":ref:`broadcast_example`"
            * Example ":ref:`targeted_input_example`"
        """
        await async_send_text(
            self.connection, self.__session_id, text, suppress_broadcast
        )

    async def async_screenshot(self) -> bytes:
        """
        Captures a PNG screenshot of the session's visible screen contents.

        :returns: PNG-encoded image data.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        check_supports_screenshot(self.connection)
        # pylint: disable=no-member
        result = await async_screenshot(self.connection, self.session_id)
        if result.screenshot_response.status == api_pb2.ScreenshotResponse.Status.Value(
            "OK"
        ):
            return result.screenshot_response.png
        raise RPCException(
            api_pb2.ScreenshotResponse.Status.Name(result.screenshot_response.status)
        )

    async def async_split_pane(
        self,
        vertical: bool = False,
        before: bool = False,
        profile: str | None = None,
        profile_customizations: LocalWriteOnlyProfile | None = None,
        profile_guid: str | None = None,
    ) -> Session:
        """
        Splits the pane, creating a new session.

        When this session is a tmux pane, the new pane always gets the tmux
        profile: `profile`, `profile_customizations` and `profile_guid` are
        ignored.

        :param vertical: If `True`, the divider is vertical, else horizontal.
        :param before: If `True`, the new session will be to the left of or
            above the session being split. Otherwise, it will be to the right
            of or below it.
        :param profile: The profile name to use. `None` for the default
            profile. Mutually exclusive with profile_guid.
        :param profile_customizations: Changes to the profile that should
            affect only this session, or `None` to make no changes.
        :param profile_guid: The GUID of the profile to use. Pass the
            `guid` of a profile from :meth:`Session.async_get_profile` to use
            that session's profile, including changes made to it in that
            session alone, or its `original_guid` to use the profile in
            Settings it is based on. Unlike a name, a GUID still works after a
            profile is renamed. Mutually exclusive with profile. Requires
            iTerm2 with API protocol 1.26 or later.

        :returns: A newly created Session.

        :throws: :class:`SplitPaneException` if something goes wrong.

        .. seealso:: Example ":ref:`broadcast_example`"
        """
        custom_dict: dict[str, str] | None
        if profile_customizations is None:
            custom_dict = None
        else:
            custom_dict = profile_customizations.values

        if profile_guid is not None:
            check_supports_profile_guid(self.connection)
        result = await async_split_pane(
            self.connection,
            self.__session_id,
            vertical,
            before,
            profile,
            profile_customizations=custom_dict,
            profile_guid=profile_guid,
        )
        # pylint: disable=no-member
        if result.split_pane_response.status == api_pb2.SplitPaneResponse.Status.Value(
            "OK"
        ):
            new_session_id = result.split_pane_response.session_id[0]
            assert Session.delegate
            session = await Session.delegate.session_delegate_create_session(
                new_session_id
            )
            if session:
                return session
            raise SplitPaneException(f"No such session {new_session_id}")
        # pylint: disable=no-member
        raise SplitPaneException(
            api_pb2.SplitPaneResponse.Status.Name(result.split_pane_response.status)
        )

    async def async_set_profile_properties(
        self, write_only_profile: LocalWriteOnlyProfile
    ) -> None:
        """
        Sets the value of properties in this session.

        When you use this function the underlying profile is not modified. The
        session will keep a copy of its profile with these modifications.

        :param write_only_profile: A write-only profile that has the desired
            changes.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso::
          * Example ":ref:`copycolor_example`"
          * Example ":ref:`settabcolor_example`"
          * Example ":ref:`increase_font_size_example`"
        """
        if supports_multiple_set_profile_properties(self.connection):
            assignments = list(write_only_profile.values.items())
            response = await async_set_profile_properties_json(
                self.connection, self.session_id, assignments
            )
            status = response.set_profile_property_response.status
            # pylint: disable=no-member
            if status != api_pb2.SetProfilePropertyResponse.Status.Value("OK"):
                raise RPCException(
                    api_pb2.SetProfilePropertyResponse.Status.Name(status)
                )
            return

        # Deprecated code path, in use by 3.3.0beta9 and earlier.
        for key, json_value in write_only_profile.values.items():
            response = await async_set_profile_property_json(
                self.connection, self.session_id, key, json_value
            )
            status = response.set_profile_property_response.status
            # pylint: disable=no-member
            if status != api_pb2.SetProfilePropertyResponse.Status.Value("OK"):
                raise RPCException(
                    api_pb2.SetProfilePropertyResponse.Status.Name(status)
                )

    async def async_get_profile(self) -> Profile:
        """
        Fetches the profile of this session

        :returns: The profile for this session, including any session-local
            changes not in the underlying profile.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso::
            * Example ":ref:`blending_example`"
            * Example ":ref:`colorhost_example`"
            * Example ":ref:`current_preset_example`"
            * Example ":ref:`random_color_example`"
        """
        response = await async_get_profile(self.connection, self.__session_id)
        status = response.get_profile_property_response.status
        # pylint: disable=no-member
        if status == api_pb2.GetProfilePropertyResponse.Status.Value("OK"):
            return Profile(
                self.__session_id,
                self.connection,
                response.get_profile_property_response.properties,
            )
        raise RPCException(api_pb2.GetProfilePropertyResponse.Status.Name(status))

    async def async_set_profile(self, profile: Profile) -> None:
        """
        Changes this session's profile.

        The profile may be an existing profile, an existing
        profile with modifications, or a previously unknown
        profile with a unique GUID.

        :param profile: The `~iterm2.profile.Profile` to use.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        await self.async_set_profile_properties(profile.local_write_only_copy)

    async def async_inject(self, data: bytes) -> None:
        """
        Injects data as though it were program output.

        :param data: A byte array to inject.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso:: Example ":ref:`cls_example`"
        """
        response = await async_inject(self.connection, data, [self.__session_id])
        status = response.inject_response.status[0]
        # pylint: disable=no-member
        if status != api_pb2.InjectResponse.Status.Value("OK"):
            raise RPCException(api_pb2.InjectResponse.Status.Name(status))

    async def async_activate(
        self, select_tab: bool = True, order_window_front: bool = True
    ) -> None:
        """
        Makes the session the active session in its tab.

        :param select_tab: Whether the tab this session is in should be
            selected.
        :param order_window_front: Whether the window this session is in should
            be brought to the front and given keyboard focus.

        .. seealso:: Example ":ref:`broadcast_example`"
        """
        await async_activate(
            self.connection,
            True,
            select_tab,
            order_window_front,
            session_id=self.__session_id,
        )

    async def async_set_variable(self, name: str, value: Any) -> None:
        """
        Sets a user-defined variable in the session.

        See the Scripting Fundamentals documentation for more information on
        user-defined variables.

        :param name: The variable's name. Must begin with "user."
        :param value: The new value to assign.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso:: Example ":ref:`escindicator_example`"
        """
        result = await async_variable(
            self.connection, self.__session_id, [(name, json.dumps(value))], []
        )
        status = result.variable_response.status
        # pylint: disable=no-member
        if status != api_pb2.VariableResponse.Status.Value("OK"):
            raise RPCException(api_pb2.VariableResponse.Status.Name(status))

    async def async_get_variable(self, name: str) -> Any:
        """
        Fetches a session variable.

        See the Scripting Fundamentals documentation for more information on
        variables.

        :param name: The variable's name.

        :returns: The variable's value or empty string if it is undefined.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso:: Example ":ref:`colorhost_example`"
        """
        result = await async_variable(self.connection, self.__session_id, [], [name])
        status = result.variable_response.status
        # pylint: disable=no-member
        if status != api_pb2.VariableResponse.Status.Value("OK"):
            raise RPCException(api_pb2.VariableResponse.Status.Name(status))
        return json.loads(result.variable_response.values[0])

    async def async_restart(self, only_if_exited: bool = False) -> None:
        """
        Restarts a session.

        :param only_if_exited: When `True`, this will raise an exception if the
            session is still running. When `False`, a running session will be
            killed and restarted.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        result = await async_restart_session(
            self.connection, self.__session_id, only_if_exited
        )
        status = result.restart_session_response.status
        # pylint: disable=no-member
        if status != api_pb2.RestartSessionResponse.Status.Value("OK"):
            raise RPCException(api_pb2.RestartSessionResponse.Status.Name(status))

    async def async_close(self, force: bool = False) -> None:
        """
        Closes the session.

        :param force: If `True`, the user will not be prompted for a
            confirmation.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        result = await async_close(
            self.connection, sessions=[self.__session_id], force=force
        )
        status = result.close_response.statuses[0]
        # pylint: disable=no-member
        if status != api_pb2.CloseResponse.Status.Value("OK"):
            raise RPCException(api_pb2.CloseResponse.Status.Name(status))

    async def async_set_grid_size(self, size: Size) -> None:
        """Sets the visible size of a session.

        Note: This is meant for tabs that contain a single pane. If split panes
        are present, use :func:`~iterm2.tab.Tab.async_update_layout` instead.

        :param size: The new size for the session, in cells.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        Note: This will fail on fullscreen windows."""
        await self._async_set_property("grid_size", size.json)

    @property
    def grid_size(self) -> api_pb2.Size | None:
        """Returns the size of the visible part of the session in cells.

        :returns: The size of the visible part of the session in cells.
        """
        return self.__grid_size

    async def async_set_buried(self, buried: bool) -> None:
        """Buries or disinters a session.

        :param buried: If `True`, bury the session. If `False`, disinter it.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        await self._async_set_property("buried", json.dumps(buried))

    async def async_get_session_note(self) -> SessionNote:
        """Returns this session's Session Note state.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        check_supports_session_note(self.connection)
        response = await async_get_property(
            self.connection, "session_note", session_id=self.session_id
        )
        status = response.get_property_response.status
        # pylint: disable=no-member
        if status != api_pb2.GetPropertyResponse.Status.Value("OK"):
            raise RPCException(api_pb2.GetPropertyResponse.Status.Name(status))
        value = json.loads(response.get_property_response.json_value)
        return SessionNote(value["text"], value["visible"], value["collapsed"])

    async def async_set_session_note(
        self,
        text: str | None = None,
        visible: bool | None = None,
        collapsed: bool | None = None,
    ) -> None:
        """Updates selected fields of this session's Session Note.

        Omitted fields retain their current values. Set ``text`` to an empty
        string to remove the note. Showing a note does not move keyboard focus.

        :param text: New plain-text contents, or ``None`` to preserve them.
        :param visible: Whether the note is shown, or ``None`` to preserve it.
        :param collapsed: Whether the note is collapsed, or ``None`` to
            preserve it.
        :throws: :class:`ValueError` if no fields are supplied.
        :throws: :class:`~iterm2.rpc.RPCException` if iTerm2 rejects the update.
        """
        check_supports_session_note(self.connection)
        value: dict[str, str | bool] = {}
        if text is not None:
            value["text"] = text
        if visible is not None:
            value["visible"] = visible
        if collapsed is not None:
            value["collapsed"] = collapsed
        if not value:
            raise ValueError("At least one Session Note field is required")
        await self._async_set_property("session_note", json.dumps(value))

    async def _async_set_property(self, key: str, json_value: str):
        """Sets a property on this session.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        response = await async_set_property(
            self.connection, key, json_value, session_id=self.session_id
        )
        status = response.set_property_response.status
        # pylint: disable=no-member
        if status != api_pb2.SetPropertyResponse.Status.Value("OK"):
            raise RPCException(api_pb2.SetPropertyResponse.Status.Name(status))
        return response

    async def async_get_selection(self) -> Selection:
        """
        :returns: The selected regions of this session. The selection will be
            empty if there is no selected text.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso:: Example ":ref:`georges_title_example`"
        """
        response = await async_get_selection(self.connection, self.session_id)
        status = response.selection_response.status
        # pylint: disable=no-member
        if status != api_pb2.SelectionResponse.Status.Value("OK"):
            raise RPCException(api_pb2.SelectionResponse.Status.Name(status))
        subs: list[SubSelection] = []
        for sub_proto in (
            response.selection_response.get_selection_response.selection.sub_selections
        ):
            start = Point(
                sub_proto.windowed_coord_range.coord_range.start.x,
                sub_proto.windowed_coord_range.coord_range.start.y,
            )
            end = Point(
                sub_proto.windowed_coord_range.coord_range.end.x,
                sub_proto.windowed_coord_range.coord_range.end.y,
            )
            coord_range = CoordRange(start, end)
            column_range = Range(
                sub_proto.windowed_coord_range.columns.location,
                sub_proto.windowed_coord_range.columns.length,
            )
            windowed_coord_range = WindowedCoordRange(coord_range, column_range)

            sub = SubSelection(
                windowed_coord_range,
                SelectionMode.from_proto_value(sub_proto.selection_mode),
                sub_proto.connected,
            )
            subs.append(sub)
        return Selection(subs)

    async def async_get_selection_text(self, selection: Selection) -> str:
        """Fetches the text within a selection region.

        :param selection: A :class:`~iterm2.selection.Selection` defining a
            region in the session.

        .. seealso::
            * :func:`async_get_selection`.
            * Example ":ref:`georges_title_example`"

        :returns: A string with the selection's contents. Discontiguous
            selections are combined with newlines."""
        grid_size = self.grid_size
        if grid_size is None:
            raise RPCException("Session has no grid size (it may be buried or a proxy)")
        return await selection.async_get_string(
            self.connection, self.session_id, grid_size.width
        )

    async def async_set_selection(self, selection: Selection) -> None:
        """
        :param selection: The regions of text to select.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.

        .. seealso:: Example ":ref:`zoom_on_screen_example`"
        """
        response = await async_set_selection(
            self.connection, self.session_id, selection
        )
        status = response.selection_response.status
        # pylint: disable=no-member
        if status != api_pb2.SelectionResponse.Status.Value("OK"):
            raise RPCException(api_pb2.SelectionResponse.Status.Name(status))

    async def async_get_line_info(self) -> SessionLineInfo:
        """
        Fetches the number of lines that are visible, in history, and that have
        been removed after history became full.

        :returns: Information about the session's wrapped lines of text.

        .. seealso:: Example ":ref:`zoom_on_screen_example`"
        """
        response = await async_get_property(
            self.connection, "number_of_lines", session_id=self.session_id
        )
        status = response.get_property_response.status
        # pylint: disable=no-member
        if status != api_pb2.GetPropertyResponse.Status.Value("OK"):
            raise RPCException(api_pb2.GetPropertyResponse.Status.Name(status))
        dictionary = json.loads(response.get_property_response.json_value)
        values = (
            dictionary["grid"],
            dictionary["history"],
            dictionary["overflow"],
            dictionary["first_visible"],
        )
        return SessionLineInfo(values)

    async def async_set_name(self, name: str) -> None:
        """Changes the session's name.

        This is equivalent to editing the session's name manually in the Edit
        Session window.

        :param name: The new name to use.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        invocation = invocation_string("iterm2.set_name", {"name": name})
        await async_invoke_method(self.connection, self.session_id, invocation, -1)

    async def async_run_tmux_command(self, command: str, timeout: float = -1) -> str:
        """Invoke a tmux command and return its result. Raises an exception if
        this session is not a tmux integration session.

        :param command: The tmux command to run.
        :param timeout: The amount of time to wait for a response, or -1 to use
            the default.

        :returns: The output from tmux.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        invocation = invocation_string("iterm2.run_tmux_command", {"command": command})
        return await async_invoke_method(
            self.connection, self.session_id, invocation, timeout
        )

    async def async_invoke_function(self, invocation: str, timeout: float = -1) -> Any:
        """
        Invoke an RPC. Could be a function registered by this or another
        script, or a built-in function.

        This invokes the RPC in the context of this session. Most user-defined
        RPCs are invoked in a session context (for example, invocations
        attached to triggers or key bindings). Default variables will be pulled
        from that scope. If you call a function from the wrong context it may
        fail because its defaults will not be set properly.

        :param invocation: A function invocation string.
        :param timeout: Max number of secondsto wait. Negative values mean to
            use the system default timeout.

        :returns: The result of the invocation if successful.

        :throws: :class:`~iterm2.rpc.RPCException` if something goes wrong.
        """
        response = await async_invoke_function(
            self.connection, invocation, session_id=self.session_id, timeout=timeout
        )
        which = response.invoke_function_response.WhichOneof("disposition")
        # pylint: disable=no-member
        if which == "error":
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

    async def async_get_coprocess(self) -> str | None:
        """
        Returns the command line of the currently running coprocess, if any.

        :returns: Whether there is a coprocess currently running.
        """
        check_supports_coprocesses(self.connection)
        invocation = invocation_string("iterm2.get_coprocess", {})
        return await async_invoke_method(
            self.connection, self.session_id, invocation, -1
        )

    async def async_stop_coprocess(self) -> bool:
        """
        Stops the currently running coprocess, if any.

        :returns: True if a coprocess was stopped or False if non was running.
        """
        check_supports_coprocesses(self.connection)
        invocation = invocation_string("iterm2.stop_coprocess", {})
        return bool(
            await async_invoke_method(self.connection, self.session_id, invocation, -1)
        )

    async def async_add_annotation(self, range: CoordRange, text: str) -> None:
        """
        Adds an annotation.

        This will not replace an existing annotation. It will always add a new one.

        Throws an exception if the range is invalid.

        :param range: The range to annotate.
        :param text: The string to annotate with.
        """
        check_supports_add_annotation(self.connection)
        args: dict[str, Any] = {
            "startX": range.start.x,
            "startY": range.start.y,
            "endX": range.end.x,
            "endY": range.end.y,
            "text": text,
        }
        invocation = invocation_string("iterm2.add_annotation", args)
        await async_invoke_method(self.connection, self.session_id, invocation, -1)

    async def async_run_coprocess(self, command_line: str) -> bool:
        """
        Runs a coprocess, provided non is already running.

        :param command_line: The command line for the new coprocess.

        :returns: True if it was launched or False if one was already running.
        """
        check_supports_coprocesses(self.connection)
        invocation = invocation_string(
            "iterm2.run_coprocess", {"commandLine": command_line}
        )
        return bool(
            await async_invoke_method(self.connection, self.session_id, invocation, -1)
        )

    async def async_load_url(self, url: str, timeout: float | None = None) -> None:
        """
        Load a URL in a browser session.

        The first time a domain is loaded, the user will be prompted to approve
        it. Once approved, that domain is remembered globally and will not
        prompt again for any script.

        :param url: The URL to load.
        :param timeout: The number of seconds to wait, including the time the
            user takes to answer the prompt. If it runs out, this raises an
            exception and the URL is not loaded, even if the user approves
            later. Defaults to ten minutes. A negative value uses iTerm2's
            default of 30 seconds.

        :raises: :class:`~iterm2.rpc.RPCException` if the session is not a
            browser session, the URL is invalid, the user denies permission,
            or the timeout runs out.

        .. seealso:: Example ":ref:`open_browser_tab_example`"
        """
        check_supports_load_url(self.connection)
        invocation = invocation_string("iterm2.load_url", {"url": url})
        await async_invoke_method(
            self.connection,
            self.session_id,
            invocation,
            _prompting_call_timeout(timeout),
        )

    async def async_set_browser_toolbar_hidden(self, hidden: bool) -> None:
        """
        Hide (or show) the toolbar of a browser session: the navigation
        buttons and URL bar. When hidden, the page fills the session. The
        Web > Show Toolbar menu item and Open Location show it again.

        :param hidden: Whether the toolbar should be hidden.

        :raises: :class:`~iterm2.rpc.RPCException` if the session is not a
            browser session.
        """
        invocation = invocation_string(
            "iterm2.browser_set_toolbar_hidden", {"hidden": 1 if hidden else 0}
        )
        await async_invoke_method(self.connection, self.session_id, invocation, -1)

    async def async_eval_javascript(
        self, js: str, timeout: float | None = None
    ) -> Any:
        """
        Run JavaScript in the page shown by a browser session and return its result.

        ``js`` is the body of an async function: it may use ``await`` and must
        ``return`` the value it wants back. The value is JSON-encoded in the page
        and decoded here, so it must be JSON-serializable.

        Only http and https pages qualify. The first time a script runs
        JavaScript on a site (such as ``https://example.com``), the user is
        asked to approve it, and may choose to remember the answer.

        :param js: The function body to run in the page.
        :param timeout: The number of seconds to wait, including the time the
            user takes to answer the prompt. If it runs out while the prompt is
            up, this raises an exception and the JavaScript does not run, even
            if the user approves later. It also limits how long the
            JavaScript may run. Defaults to ten minutes. A negative value uses
            iTerm2's default of 30 seconds.
        :returns: The decoded return value.

        :raises: :class:`~iterm2.rpc.RPCException` if the session is not a
            browser session, the JavaScript throws (the exception's message is
            included), the user denies permission, or the timeout runs out.
        """
        check_supports_browser_scripting(self.connection)
        invocation = invocation_string("iterm2.browser_eval_js", {"js": js})
        result = await async_invoke_method(
            self.connection,
            self.session_id,
            invocation,
            _prompting_call_timeout(timeout),
        )
        return json.loads(result) if isinstance(result, str) else result

    async def async_move_to_new_tab(
        self, window: Window | None = None, tab_index: int | None = None
    ) -> str | None:
        """
        Move this session from a split pane into a new tab.

        The session must be one of at least two sessions in its current tab.

        :param window: The window to create the tab in. If `None`, the
            session's current window is used.
        :param tab_index: The position for the new tab in the tab bar
            (0=first). If `None`, the tab is placed after the session's
            current tab (same window) or at the end (different window).
        :returns: The new tab's ID as a string, or `None` if the session
            is a tmux client (tmux moves are handled asynchronously).

        :throws: :class:`~iterm2.rpc.RPCException` if the move fails.

        .. seealso::
            * :meth:`async_move_to_new_window`
            * :meth:`App.async_move_session_beside
                <iterm2.app.App.async_move_session_beside>`
        """
        check_supports_move_session_to_tab_or_window(self.connection)
        args: dict[str, Any] = {"session": self.session_id}
        if window is not None:
            args["window_id"] = window.window_id
        if tab_index is not None:
            args["tab_index"] = tab_index
        invocation = invocation_string("iterm2.move_session_to_new_tab", args)
        response = await async_invoke_function(self.connection, invocation)
        which = response.invoke_function_response.WhichOneof("disposition")
        if which == "error":
            raise RPCException(
                "{}: {}".format(
                    api_pb2.InvokeFunctionResponse.Status.Name(
                        response.invoke_function_response.error.status
                    ),
                    response.invoke_function_response.error.error_reason,
                )
            )
        return json.loads(response.invoke_function_response.success.json_result)

    async def async_move_to_new_window(self) -> str | None:
        """
        Move this session from a split pane into a new window.

        The session must be one of at least two sessions in its current tab,
        or be in a window with multiple tabs.

        :returns: The new window's ID as a string, or `None` if the session
            is a tmux client (tmux moves are handled asynchronously).

        :throws: :class:`~iterm2.rpc.RPCException` if the move fails.

        .. seealso::
            * :meth:`async_move_to_new_tab`
            * :meth:`App.async_move_session_beside
                <iterm2.app.App.async_move_session_beside>`
        """
        check_supports_move_session_to_tab_or_window(self.connection)
        invocation = invocation_string(
            "iterm2.move_session_to_new_window", {"session": self.session_id}
        )
        response = await async_invoke_function(self.connection, invocation)
        which = response.invoke_function_response.WhichOneof("disposition")
        if which == "error":
            raise RPCException(
                "{}: {}".format(
                    api_pb2.InvokeFunctionResponse.Status.Name(
                        response.invoke_function_response.error.status
                    ),
                    response.invoke_function_response.error.error_reason,
                )
            )
        return json.loads(response.invoke_function_response.success.json_result)

    async def async_dock(self) -> None:
        """
        Moves this floating pane into its tab's split panes, to the right of
        the split pane used most recently.

        :throws: :class:`~iterm2.rpc.RPCException` if the session is not in a
            floating pane or cannot be docked now.
        """
        await async_invoke_floating_pane_function(
            self.connection, "iterm2.dock_floating_pane", {"session": self.session_id}
        )

    async def async_set_floating_frame(self, frame: Frame) -> None:
        """
        Moves and resizes this floating pane.

        :param frame: The new frame in points, with the origin at the tab's
            top left and y increasing downward, as `frame` reports it. The
            size is rounded to whole cells and the frame is kept inside the
            tab.

        :throws: :class:`~iterm2.rpc.RPCException` if the session is not in a
            floating pane or cannot be moved now.
        :throws: ValueError if a coordinate or size is not a finite number.
        """
        values = [frame.origin.x, frame.origin.y, frame.size.width, frame.size.height]
        if not all(math.isfinite(value) for value in values):
            raise ValueError(f"The frame must be finite numbers: {values}")
        await async_invoke_floating_pane_function(
            self.connection,
            "iterm2.set_floating_pane_frame",
            {
                "session": self.session_id,
                "x": frame.origin.x,
                "y": frame.origin.y,
                "width": frame.size.width,
                "height": frame.size.height,
            },
        )

    async def async_bring_to_front(self) -> None:
        """
        Puts this floating pane in front of the tab's other floating panes.

        :throws: :class:`~iterm2.rpc.RPCException` if the session is not in a
            floating pane.
        """
        await async_invoke_floating_pane_function(
            self.connection,
            "iterm2.raise_floating_pane",
            {"session": self.session_id, "to_front": True},
        )

    async def async_send_to_back(self) -> None:
        """
        Puts this floating pane behind the tab's other floating panes.

        :throws: :class:`~iterm2.rpc.RPCException` if the session is not in a
            floating pane.
        """
        await async_invoke_floating_pane_function(
            self.connection,
            "iterm2.raise_floating_pane",
            {"session": self.session_id, "to_front": False},
        )


async def async_invoke_floating_pane_function(
    connection: Connection, name: str, args: dict[str, Any]
):
    """Invokes one of iTerm2's floating pane functions and returns its result.

    :param connection: A :class:`~iterm2.connection.Connection`.
    :param name: The name of the floating pane function to invoke.
    :param args: A dictionary of arguments to pass to the function.

    :returns: The result of the function, or `None` if it returns nothing.

    Do not call this yourself. It is shared by Session and Tab.
    """
    check_supports_floating_panes(connection)
    invocation = invocation_string(name, args)
    response = await async_invoke_function(connection, invocation)
    which = response.invoke_function_response.WhichOneof("disposition")
    if which == "error":
        raise RPCException(
            "{}: {}".format(
                api_pb2.InvokeFunctionResponse.Status.Name(
                    response.invoke_function_response.error.status
                ),
                response.invoke_function_response.error.error_reason,
            )
        )
    result = response.invoke_function_response.success.json_result
    # A function that returns nothing gives an empty result.
    return json.loads(result) if result else None


class InvalidSessionId(Exception):
    """The specified session ID is not allowed in this method."""


class ProxySession(Session):
    """A proxy for a Session.

    This is used when you specify an abstract session ID like "all" or
    "active".  Since the session or set of sessions that refers to is
    ever-changing, this proxy stands in for the real thing. It may limit
    functionality since it doesn't make sense to, for example, get the screen
    contents of "all" sessions.
    """

    def __init__(self, connection: Connection, session_id: str) -> None:
        # Proxies have no split tree link, so describe the abstract session
        # ID with a summary instead.
        summary = api_pb2.SessionSummary()
        summary.unique_identifier = session_id
        super().__init__(connection, None, summary)
        self.buried = False
        self.__session_id = session_id

    def __repr__(self):
        return f"<ProxySession {self.__session_id}>"

    def pretty_str(self, indent: str = "") -> str:
        return f"{indent}ProxySession {self.__session_id}"
