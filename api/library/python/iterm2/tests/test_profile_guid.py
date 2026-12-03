"""Tests for profile_guid in create_tab, create, and split_pane."""

import asyncio
from types import SimpleNamespace

import pytest

import iterm2


class StopAfterSend(Exception):
    """Raised by the fake connection once it has captured the request."""


class FakeConnection:
    def __init__(self, protocol_version):
        self.iterm2_protocol_version = protocol_version
        self.requests = []

    async def async_send_message(self, request):
        self.requests.append(request)
        raise StopAfterSend()


def send(connection, coroutine):
    with pytest.raises(StopAfterSend):
        asyncio.run(coroutine)
    assert len(connection.requests) == 1
    return connection.requests[0]


def make_window(connection):
    proto = iterm2.api_pb2.ListSessionsResponse.Window()
    proto.window_id = "w"
    tab = proto.tabs.add()
    tab.tab_id = "1"
    tab.root.links.add().session.unique_identifier = "s"
    return iterm2.Window.create_from_proto(connection, proto)


def make_session(connection):
    summary = iterm2.api_pb2.SessionSummary()
    summary.unique_identifier = "target"
    return iterm2.Session(connection, None, summary)


def test_create_tab_sends_the_guid():
    connection = FakeConnection((1, 26))
    window = make_window(connection)
    request = send(
        connection, window.async_create_tab(profile_guid="guid")
    ).create_tab_request
    assert request.profile_guid == "guid"
    assert request.window_id == "w"
    assert not request.HasField("profile_name")


def test_create_window_sends_the_guid():
    connection = FakeConnection((1, 26))
    request = send(
        connection,
        iterm2.Window.async_create(connection, profile_guid="guid"),
    ).create_tab_request
    assert request.profile_guid == "guid"
    assert not request.HasField("window_id")


def test_split_pane_sends_the_guid():
    connection = FakeConnection((1, 26))
    session = make_session(connection)
    request = send(
        connection, session.async_split_pane(profile_guid="guid")
    ).split_pane_request
    assert request.profile_guid == "guid"
    assert request.session == "target"
    assert not request.HasField("profile_name")


def test_unset_by_default():
    connection = FakeConnection((1, 25))
    window = make_window(connection)
    request = send(connection, window.async_create_tab()).create_tab_request
    assert not request.HasField("profile_guid")


@pytest.mark.parametrize(
    "call",
    [
        lambda c: make_window(c).async_create_tab(profile_guid="s"),
        lambda c: iterm2.Window.async_create(c, profile_guid="s"),
        lambda c: make_session(c).async_split_pane(profile_guid="s"),
    ],
)
def test_an_old_app_is_rejected(call):
    connection = FakeConnection((1, 25))
    with pytest.raises(iterm2.capabilities.AppVersionTooOld):
        asyncio.run(call(connection))
    assert connection.requests == []
