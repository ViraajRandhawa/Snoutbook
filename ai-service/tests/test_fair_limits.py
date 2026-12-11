"""One account can't hog berry (H7), a big Add fits (M10), the limiter is thread-safe (L33)."""

from __future__ import annotations

import asyncio
import threading
from typing import Any

import pytest
from starlette.requests import Request

from app.config import Settings
from app.deps import RateLimiter, is_heavy
from app.errors import RateLimited
from app.load_guard import LoadGuard, ServerBusy


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


def passes(limiter: RateLimiter, uid: str, n: int, *, heavy: bool = False) -> int:
    ok = 0
    for _ in range(n):
        try:
            limiter.check(uid, heavy=heavy)
            ok += 1
        except RateLimited:
            pass
    return ok


def test_a_big_add_fits_and_a_steady_stream_is_slowed() -> None:
    clock = Clock()
    limiter = RateLimiter(60, heavy_burst=30, heavy_per_minute=15, clock=clock)
    # A dog with its photos: uploads, index calls and one check, all at once.
    assert passes(limiter, "u", 30, heavy=True) == 30
    assert passes(limiter, "u", 1, heavy=True) == 0
    clock.now += 60  # a minute later: 15 more heavy calls, not 30
    assert passes(limiter, "u", 30, heavy=True) == 15
    assert passes(limiter, "other", 1, heavy=True) == 1  # per account


def test_light_calls_have_their_own_allowance() -> None:
    clock = Clock()
    limiter = RateLimiter(60, heavy_burst=2, heavy_per_minute=1, clock=clock)
    assert passes(limiter, "u", 2, heavy=True) == 2
    assert passes(limiter, "u", 58) == 58  # heavy ones also counted as calls
    assert passes(limiter, "u", 1) == 0


def test_zero_disables() -> None:
    assert passes(RateLimiter(0), "u", 500, heavy=True) == 500


def test_the_limiter_counts_exactly_under_threads() -> None:
    limiter = RateLimiter(10_000, heavy_burst=0, clock=lambda: 5.0)  # no refill: time stands
    ok: list[int] = []
    start = threading.Barrier(8)

    def hammer() -> None:
        start.wait()
        ok.append(passes(limiter, "u", 2_000))

    threads = [threading.Thread(target=hammer) for _ in range(8)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert sum(ok) == 10_000


def test_idle_accounts_are_forgotten() -> None:
    clock = Clock()
    limiter = RateLimiter(60, clock=clock)
    for i in range(200):
        limiter.check(f"guest{i}")
    clock.now += 3600
    limiter.check("late")
    assert len(limiter._buckets) == 1


def request(method: str, path: str) -> Request:
    return Request(
        {"type": "http", "method": method, "path": path, "headers": [], "query_string": b""}
    )


@pytest.mark.parametrize(
    ("method", "path", "heavy"),
    [
        ("POST", "/v1/analyze", True),
        ("POST", "/v1/breed", True),
        ("POST", "/v1/images/check", True),
        ("POST", "/v1/dogs/d1/photos/p1/index", True),
        ("PUT", "/v1/dogs/d1/photos/p1", True),
        ("PUT", "/v1/me/avatar", True),
        ("DELETE", "/v1/dogs/d1/photos/p1", False),
        ("DELETE", "/v1/dogs/d1/photos/p1/index", False),
        ("POST", "/v1/meets", False),
        ("GET", "/v1/analyze", False),
    ],
)
def test_which_calls_are_heavy(method: str, path: str, heavy: bool) -> None:
    assert is_heavy(request(method, path)) is heavy


def guard() -> LoadGuard:
    settings = Settings(shed_enabled=True, shed_max_inflight=1, shed_max_queued=1)
    return LoadGuard(settings, load=lambda: 0.1, mem_psi=lambda: 0.0, viewers=lambda: 0)


def test_one_account_takes_one_place_and_another_still_gets_in() -> None:
    async def main() -> list[Any]:
        g = guard()
        release = threading.Event()

        def slow() -> str:
            release.wait(5)
            return "a"

        a1 = asyncio.create_task(g.run(slow, uid="a"))
        await asyncio.sleep(0.05)
        a2 = asyncio.create_task(g.run(lambda: "a2", uid="a"))  # waits its own turn
        await asyncio.sleep(0.05)
        assert (g.inflight, g.queued) == (1, 0)  # a2 is not in the shared queue
        with pytest.raises(RateLimited):  # a third from the same account: 429, not 503
            await g.run(lambda: "a3", uid="a")
        b = asyncio.create_task(g.run(lambda: "b", uid="b"))  # someone else: queued, not shed
        await asyncio.sleep(0.05)
        assert g.queued == 1
        release.set()
        return [await a1, await b, await a2]

    assert asyncio.run(main()) == ["a", "b", "a2"]


def test_without_a_uid_the_guard_sheds_as_before() -> None:
    async def main() -> None:
        g = guard()
        release = threading.Event()
        first = asyncio.create_task(g.run(lambda: release.wait(5)))
        await asyncio.sleep(0.05)
        second = asyncio.create_task(g.run(lambda: None))
        await asyncio.sleep(0.05)
        with pytest.raises(ServerBusy):
            await g.run(lambda: None)
        release.set()
        await first
        await second
        assert g._turns == {}

    asyncio.run(main())
