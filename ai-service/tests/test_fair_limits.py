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
from app.load_guard import INDEX_PER_UID_WAITING, OWN_CALLS_WAITING, LoadGuard, ServerBusy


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


def test_a_day_of_scans_has_an_end() -> None:
    clock = Clock()
    limiter = RateLimiter(60, heavy_burst=30, heavy_per_minute=15, heavy_per_day=100, clock=clock)
    ok = 0
    for _ in range(60):  # an hour at full speed
        ok += passes(limiter, "u", 15, heavy=True)
        clock.now += 60
    assert 100 <= ok <= 105  # the day's 100, and the few that came back in the hour
    with pytest.raises(RateLimited, match="a lot today"):
        limiter.check("u", heavy=True)
    assert passes(limiter, "u", 10) == 10  # everything else goes on
    assert passes(limiter, "other", 1, heavy=True) == 1
    clock.now += 86_400
    assert passes(limiter, "u", 30, heavy=True) == 30


def test_a_used_up_day_is_remembered_while_others_come_and_go() -> None:
    clock = Clock()
    limiter = RateLimiter(60, heavy_burst=30, heavy_per_minute=15, heavy_per_day=30, clock=clock)
    assert passes(limiter, "u", 30, heavy=True) == 30
    for i in range(200):
        limiter.check(f"guest{i}")
    clock.now += 600  # the minute's allowance is back, the day's is not
    limiter.check("late")
    assert set(limiter._buckets) == {"u", "late"}
    assert passes(limiter, "u", 5, heavy=True) == 0


def test_the_daily_limit_can_be_off() -> None:
    clock = Clock()
    limiter = RateLimiter(0, heavy_per_day=1, clock=clock)
    assert passes(limiter, "u", 50, heavy=True) == 50
    limiter = RateLimiter(60, heavy_burst=30, heavy_per_day=0, clock=clock)
    assert passes(limiter, "u", 30, heavy=True) == 30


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
    return LoadGuard(
        settings,
        load=lambda: 0.1,
        mem_psi=lambda: 0.0,
        host_mem_psi=lambda: 0.0,
        viewers=lambda: 0,
        cpu_psi=lambda: 0.0,
    )


def test_one_account_has_one_call_in_and_another_still_gets_in() -> None:
    async def main() -> list[Any]:
        g = guard()
        release = threading.Event()

        def slow() -> str:
            release.wait(5)
            return "a"

        a1 = asyncio.create_task(g.run(slow, uid="a"))
        await asyncio.sleep(0.05)
        with pytest.raises(RateLimited):  # a second from the same account: 429, not 503
            await g.run(lambda: "a2", uid="a")
        b = asyncio.create_task(g.run(lambda: "b", uid="b"))  # someone else: queued, not shed
        await asyncio.sleep(0.05)
        assert (g.inflight, g.queued) == (1, 1)
        release.set()
        out = [await a1, await b]
        out.append(await g.run(lambda: "a again", uid="a"))  # its turn is free again
        assert g._turns == {}
        return out

    assert asyncio.run(main()) == ["a", "b", "a again"]


def test_a_new_dogs_index_calls_queue_behind_each_other() -> None:
    async def main() -> list[str]:
        g = guard()
        n = INDEX_PER_UID_WAITING + 1  # one running, the rest waiting
        calls = [g.run(str, i, uid="a", may_wait=INDEX_PER_UID_WAITING) for i in range(n)]
        results = await asyncio.gather(*calls)
        with pytest.raises(RateLimited):  # past that: 429
            blocker = threading.Event()
            running = [
                asyncio.create_task(g.run(blocker.wait, 5, uid="b", may_wait=1)) for _ in range(2)
            ]
            await asyncio.sleep(0.05)
            try:
                await g.run(str, 0, uid="b", may_wait=1)
            finally:
                blocker.set()
                await asyncio.gather(*running)
        return results

    assert asyncio.run(main()) == [str(i) for i in range(INDEX_PER_UID_WAITING + 1)]


def test_the_next_upload_waits_behind_the_last_photos_index() -> None:
    """The Edit sheet uploads the next photo while the last one's index call
    still runs (addBodyPhotos doesn't wait for it): that upload, a scan right
    after a new dog, or an image check takes its turn instead of a 429."""

    async def main() -> list[str]:
        g = guard()
        release = threading.Event()

        def index() -> str:
            release.wait(5)
            return "index"

        running = asyncio.create_task(g.run(index, uid="a", may_wait=INDEX_PER_UID_WAITING))
        await asyncio.sleep(0.05)
        upload = asyncio.create_task(g.run(lambda: "upload", uid="a", may_wait=OWN_CALLS_WAITING))
        await asyncio.sleep(0.05)
        assert not upload.done()  # waiting its turn, not refused
        release.set()
        out = [await running, await upload]
        assert g._turns == {}
        return out

    assert asyncio.run(main()) == ["index", "upload"]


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
