"""Tests for iterm2.statusbar."""

from __future__ import annotations

import base64

import pytest

from iterm2 import api_pb2
from iterm2.statusbar import StatusBarComponent


def test_status_bar_icon_does_not_print_decoded_bytes(
    capsys: pytest.CaptureFixture[str],
):
    """Constructing StatusBarComponent.Icon must not dump decoded bytes to stdout."""
    raw = b"\x89PNG\r\n\x1a\nfake-icon-bytes"
    encoded = base64.b64encode(raw).decode("ascii")

    icon = StatusBarComponent.Icon(2, encoded)
    captured = capsys.readouterr()

    assert captured.out == ""
    assert captured.err == ""

    proto = icon.to_status_bar_icon()
    assert proto.scale == 2
    assert proto.data == raw


def test_status_bar_component_serializes_icons_without_output(
    capsys: pytest.CaptureFixture[str],
):
    """StatusBarComponent preserves icon scale and payload in protobuf output."""
    raw_1x = b"\x89PNG\r\n\x1a\n1x"
    raw_2x = b"\x89PNG\r\n\x1a\n2x"
    icons = [
        StatusBarComponent.Icon(1, base64.b64encode(raw_1x).decode("ascii")),
        StatusBarComponent.Icon(2, base64.b64encode(raw_2x).decode("ascii")),
    ]
    component = StatusBarComponent(
        short_description="Test",
        detailed_description="Test component",
        knobs=[],
        exemplar="test",
        update_cadence=None,
        identifier="com.example.test",
        icons=icons,
    )
    proto = api_pb2.RPCRegistrationRequest.StatusBarComponentAttributes()
    component.set_fields_in_proto(proto)

    captured = capsys.readouterr()
    assert captured.out == ""
    assert captured.err == ""
    assert [(icon.scale, icon.data) for icon in proto.icons] == [
        (1, raw_1x),
        (2, raw_2x),
    ]
