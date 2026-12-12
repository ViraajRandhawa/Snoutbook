"""The service's copy of the app's word filter (name_filter.py) must hold the
same words as the app's (comment_filter.dart) and refuse what it refuses."""

from __future__ import annotations

import pathlib
import re

import pytest

from app.admin import name_filter
from app.admin.name_filter import is_blocked

DART = (
    pathlib.Path(__file__).resolve().parents[2]
    / "app/lib/features/comments/application/comment_filter.dart"
)


def _dart_list(name: str) -> tuple[str, ...]:
    body = re.search(rf"const {name} = <String>\[(.*?)\];", DART.read_text(), re.S)
    assert body, name
    return tuple(re.findall(r"'([^']*)'", body.group(1)))


@pytest.mark.parametrize(
    ("dart", "python"),
    [("_words", "_WORDS"), ("_fragments", "_FRAGMENTS"), ("_phrases", "_PHRASES")],
)
def test_the_lists_match_the_apps(dart: str, python: str) -> None:
    assert getattr(name_filter, python) == _dart_list(dart)


def test_the_leet_map_matches_the_apps() -> None:
    body = re.search(r"const _leet = <String, String>\{(.*?)\};", DART.read_text(), re.S)
    assert body
    pairs = dict(re.findall(r"r?'([^']*)':\s*'([^']*)'", body.group(1)))
    assert pairs == name_filter._LEET


@pytest.mark.parametrize(
    "name",
    [
        "Bitch",
        "b1tch",
        "f u c k",
        "Fuuuuck",
        "motherfucker",
        "Chutiya",
        "bhosdiwala",
        "हरामी",
        "लौड़ा",
        "kill yourself",
        "k y s",
        "Spic dog",
    ],
)
def test_blocks_what_the_app_blocks(name: str) -> None:
    assert is_blocked(name)


@pytest.mark.parametrize(
    "name", ["Bruno", "Kaalu", "Sheru", "Moti", "Scunthorpe", "Ladoo", "Raja Babu", "भूरा", ""]
)
def test_lets_ordinary_names_through(name: str) -> None:
    assert not is_blocked(name)
