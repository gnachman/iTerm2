"""Tests for App.async_move_session_beside."""

import asyncio
from types import SimpleNamespace

import pytest

import iterm2


def move_beside(monkeypatch, protocol_version, side):
    invocations = []

    async def fake_invoke(connection, invocation, timeout=-1):
        invocations.append(invocation)

    monkeypatch.setattr(iterm2.app, "async_invoke_function", fake_invoke)
    connection = SimpleNamespace(iterm2_protocol_version=protocol_version)
    app = SimpleNamespace(connection=connection)
    asyncio.run(
        iterm2.App.async_move_session_beside(
            app,
            SimpleNamespace(session_id="source"),
            SimpleNamespace(session_id="dest"),
            side,
        )
    )
    return invocations


@pytest.mark.parametrize(
    "side, value",
    [
        (iterm2.NavigationDirection.LEFT, "left"),
        (iterm2.NavigationDirection.RIGHT, "right"),
        (iterm2.NavigationDirection.ABOVE, "above"),
        (iterm2.NavigationDirection.BELOW, "below"),
    ],
)
def test_passes_the_side_through(monkeypatch, side, value):
    assert move_beside(monkeypatch, (1, 25), side) == [
        'iterm2.move_session_beside(session: "source", destination: "dest", '
        f'side: "{value}")'
    ]


def test_an_old_app_is_rejected(monkeypatch):
    with pytest.raises(iterm2.capabilities.AppVersionTooOld):
        move_beside(monkeypatch, (1, 24), iterm2.NavigationDirection.ABOVE)
