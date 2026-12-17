import time

from waitlist_notify import due, title


def at(hour: int) -> float:
    t = time.localtime()
    return time.mktime((t.tm_year, t.tm_mon, t.tm_mday, hour, 30, 0, 0, 0, -1))


def test_one_sign_up() -> None:
    assert title(["ig"], 5) == "Snoutbook Android waitlist: new sign-up (from ig). 5 on the list."


def test_several_are_summed_by_source() -> None:
    assert title(["ig", "direct", "ig"], 8) == (
        "Snoutbook Android waitlist: 3 new sign-ups (2 from ig, 1 from direct). 8 on the list."
    )


def test_no_email_address_can_reach_the_notice() -> None:
    assert "@" not in title(["ig"] * 3, 3)


def test_quiet_hours() -> None:
    assert not due(at(23)) and not due(at(3)) and not due(at(7))
    assert due(at(8)) and due(at(12)) and due(at(22))
