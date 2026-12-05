"""The round 8 name resync (resync_names.py, R12): pure plan, no Firebase."""

from __future__ import annotations

from resync_names import plan


def test_the_auth_name_wins_over_a_stale_users_doc() -> None:
    # The bug Vortex saw: the board said "nanaki randhawa", the app "derek randhawa".
    fixes = plan(
        {"u-d": "derek randhawa"},
        {"u-d": {"displayName": "nanaki randhawa"}},
        {"u-d": {"name": "nanaki randhawa", "points": 9}},
    )
    assert [(f.uid, f.name, f.user_changes, f.score_changes) for f in fixes] == [
        ("u-d", "derek randhawa", True, True)
    ]


def test_a_users_doc_name_stands_when_auth_has_none() -> None:
    fixes = plan({"u-a": None}, {"u-a": {"displayName": "Asha"}}, {"u-a": {"name": "Warm Buddy"}})
    assert [(f.name, f.user_changes, f.score_changes) for f in fixes] == [("Asha", False, True)]


def test_generated_names_come_off_and_nobody_gets_one() -> None:
    fixes = plan(
        {"u-g": ""},
        {"u-g": {"displayName": "Snug Visitor"}},
        {"u-g": {"name": "Someone"}},
    )
    (f,) = fixes
    assert f.name is None and not f.user_changes and f.score_changes
    assert f.row().split("\t")[-2:] == ["-", "scores"]


def test_names_already_right_are_left_alone() -> None:
    assert plan(
        {"u-a": "Asha", "u-b": None},
        {"u-a": {"displayName": "Asha"}, "u-b": {"displayName": "Bo"}},
        {"u-a": {"name": "Asha"}},
    ) == []


def test_a_person_with_no_score_only_gets_their_users_doc_fixed() -> None:
    (f,) = plan({"u-a": "Asha R"}, {"u-a": {"displayName": "Asha"}}, {})
    assert f.user_changes and not f.score_changes and f.row().endswith("\tusers")
