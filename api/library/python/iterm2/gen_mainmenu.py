#!/usr/bin/env python3

import string
import xml.etree.ElementTree as ET


def search_container(path, container, f):
    if container is None:
        return
    for item in container.findall("menuItem"):
        if "isSeparatorItem" in item.attrib:
            continue
        menu = item.find("menu")
        title = item.attrib["title"]
        this_path = path + [title]
        if menu is not None:
            search_container(this_path, menu.find("items"), f)
        else:
            try:
                identifier = item.attrib["identifier"]
                f(this_path, identifier)
            except:
                print(f"Bogus item: {item.attrib}", file=sys.stderr)
                raise


class RemoveNonAlphanumeric:
    def __init__(self, keep=string.digits + string.ascii_letters + "_"):
        self.comp = dict((ord(c), c) for c in keep)

    def __getitem__(self, k):
        return self.comp.get(k)


class Emitter:
    def __init__(self):
        self.needsNewline = False

    def emit(self, node, depth, amendments, comment=""):
        amendments = dict(amendments)
        for k in node:
            for line in self.emit_impl(k, node[k], depth, amendments, comment):
                yield line
            if k in amendments:
                del amendments[k]
        for k in amendments:
            for line in self.emit_impl(
                k,
                amendments[k],
                depth,
                {},
                "  #: Deprecated - this has moved elsewhere.",
            ):
                yield line

    def emit_impl(self, k, v, depth, amendments, comment=""):
        if isinstance(v, dict):
            if self.needsNewline:
                yield ""
            if depth > 1:
                # A submenu nested in another menu's enum is a namespace, not
                # one of that enum's members.
                yield f"{'    ' * depth}@_nonmember"
            yield f"{'    ' * depth}class {k.translate(RemoveNonAlphanumeric())}(enum.Enum):"
            yield f"{'    ' * (depth + 1)}_value_: MenuItemIdentifier"

            for line in Emitter().emit(v, depth + 1, amendments.get(k, {}), comment):
                yield line
            yield ""
        else:
            self.needsNewline = True
            yield f'{"    " * depth}{k.upper().replace(" ", "_").translate(RemoveNonAlphanumeric())} = MenuItemIdentifier("{v[0]}", "{v[1]}"){comment}'


def gen_menu_items_impl(items):
    tree = {}

    def build_tree(titlepath, identifier):
        current = tree
        for child in titlepath[:-1]:
            if child not in current:
                current[child] = {}
            current = current[child]
        current[titlepath[-1]] = (titlepath[-1], identifier)

    search_container([], items, build_tree)

    result = []
    legacy = {
        "Session": {"Log": {"Save Contents": ("Save Contents…", "Log.SaveContents")}},
        "Edit": {
            "Copy with Styles": ("Copy with Styles", "Copy with Styles"),
            "Copy with Control Sequences": (
                "Copy with Control Sequences",
                "Copy with Control Sequences",
            ),
        },
    }
    for line in Emitter().emit(tree, 1, legacy):
        result.append(line)
    return "\n".join(result)


def items():
    tree = ET.parse("../../../../sources/MainMenu/Base.lproj/MainMenu.xib")
    items = tree.getroot().find("objects").find("menu").find("items")
    return items


def gen_menu_items():
    return gen_menu_items_impl(items())


print(
    """\"\"\"Defines interfaces for accessing menu items.\"\"\"
from __future__ import annotations

import enum
import sys
from typing import TYPE_CHECKING

from . import api_pb2
from .rpc import async_menu_item

if TYPE_CHECKING:
    from .connection import Connection

if sys.version_info >= (3, 11):
    from enum import nonmember as _nonmember
else:
    # Enum doesn't make descriptors into members, and a staticmethod returns
    # the class it wraps when accessed.
    def _nonmember(cls):
        return staticmethod(cls)

class MenuItemException(Exception):
    \"\"\"A problem was encountered while selecting a menu item.\"\"\"


class MenuItemState:
    \"\"\"Describes the current state of a menu item.\"\"\"
    def __init__(self, checked: bool, enabled: bool) -> None:
        self.__checked = checked
        self.__enabled = enabled

    @property
    def checked(self) -> bool:
        \"\"\"Is the menu item checked? A `bool` property.\"\"\"
        return self.__checked

    @property
    def enabled(self) -> bool:
        \"\"\"
        Is the menu item enabled (i.e., it can be selected)? A `bool`
        property.
        \"\"\"
        return self.__enabled

class MenuItemIdentifier:
    def __init__(self, title: str, identifier: str | None) -> None:
        self.__title = title
        self.__identifier = identifier

    def __repr__(self):
        return f'[MenuItemIdentifier title={self.title} id={self.identifier}]'

    @property
    def title(self) -> str:
        return self.__title

    @property
    def identifier(self) -> str | None:
        return self.__identifier

    def _encode(self) -> str:
        # Encodes to a key binding parameter.
        if self.__identifier is None:
            return self.__title
        return self.__title + "\\n" + self.__identifier

class MainMenu:
    \"\"\"Represents the app's main menu.\"\"\"

    @staticmethod
    async def async_select_menu_item(
            connection: Connection,
            identifier: str) -> None:
        \"\"\"Selects a menu item.

        :param identifier: A string. See list of identifiers in :doc:`menu_ids`

        :throws MenuItemException: if something goes wrong.

        .. seealso:: Example ":ref:`zoom_on_screen_example`"
        \"\"\"
        response = await async_menu_item(
            connection, identifier, False)
        status = response.menu_item_response.status
        # pylint: disable=no-member
        if status != api_pb2.MenuItemResponse.Status.Value("OK"):
            raise MenuItemException(
                api_pb2.MenuItemResponse.Status.Name(status))

    @staticmethod
    async def async_get_menu_item_state(
            connection: Connection,
            identifier: str) -> MenuItemState:
        \"\"\"Queries a menu item for its state.

        :param identifier: A string. See list of identifiers in :doc:`menu_ids`

        :throws MenuItemException: if something goes wrong.
        \"\"\"
        response = await async_menu_item(
            connection, identifier, True)
        status = response.menu_item_response.status
        # pylint: disable=no-member
        if status != api_pb2.MenuItemResponse.Status.Value("OK"):
            raise MenuItemException(
                api_pb2.MenuItemResponse.Status.Name(status))
        return MenuItemState(
            response.menu_item_response.checked,
            response.menu_item_response.enabled)

"""
    + gen_menu_items()
)
