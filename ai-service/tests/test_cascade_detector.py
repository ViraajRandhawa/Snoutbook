"""CascadeDetector selection logic (BUG-027 / BUG-029 / BUG-031).

Torch-free: the cascade's job is *choosing between two opinions*, and that
decision is worth pinning independently of the two models it happens to wrap.
The real-model numbers live in docs/03-ai/model-registry.md.
"""

from __future__ import annotations

from app.pipeline.detection import CascadeDetector, RawDetection

_BOX = (10.0, 10.0, 100.0, 100.0)


class _StubDetector:
    """Returns a fixed list and counts how many times it ran."""

    model_id = "stub"

    def __init__(self, detections: list[RawDetection]) -> None:
        self._detections = detections
        self.calls = 0

    def detect(self, image: object) -> list[RawDetection]:
        self.calls += 1
        return self._detections


def _cascade(primary: list[RawDetection], fallback: list[RawDetection]):
    p, f = _StubDetector(primary), _StubDetector(fallback)
    return CascadeDetector(primary=p, fallback=f, min_confidence=0.5), p, f


def test_confident_primary_short_circuits_the_fallback() -> None:
    """The common path must not pay for the second model at all."""
    strong = [RawDetection(bbox=_BOX, confidence=0.98)]
    cascade, primary, fallback = _cascade(strong, [RawDetection(bbox=_BOX, confidence=0.99)])

    assert cascade.detect(object()) == strong
    assert primary.calls == 1
    assert fallback.calls == 0, "the fallback ran on a photo that did not need it"


def test_fallback_rescues_what_the_primary_cannot_see() -> None:
    """BUG-029's shape: SSDLite sees nothing, FasterRCNN sees the dog clearly."""
    rescue = [RawDetection(bbox=_BOX, confidence=0.82)]
    cascade, _, fallback = _cascade([], rescue)

    assert cascade.detect(object()) == rescue
    assert fallback.calls == 1


def test_a_confident_primary_below_the_gate_still_wins_if_the_fallback_is_worse() -> None:
    """BUG-031's shape, inverted: the fallback must not be allowed to *lose*
    information. A sleeping Indie measured 0.983 on the primary and 0.064 on the
    fallback; whichever is consulted second must never overwrite a better answer."""
    better = [RawDetection(bbox=_BOX, confidence=0.44)]
    worse = [RawDetection(bbox=_BOX, confidence=0.06)]
    cascade, _, fallback = _cascade(better, worse)

    assert cascade.detect(object()) == better
    assert fallback.calls == 1, "it should still ask, it just should not believe the answer"


def test_both_blind_returns_the_primary_rather_than_inventing_one() -> None:
    cascade, _, _ = _cascade([], [])
    assert cascade.detect(object()) == []


def test_the_gate_threshold_is_what_decides_escalation() -> None:
    """The cascade predicts the gate; a value at the bar must not escalate."""
    at_bar = [RawDetection(bbox=_BOX, confidence=0.5)]
    cascade, _, fallback = _cascade(at_bar, [RawDetection(bbox=_BOX, confidence=0.9)])

    assert cascade.detect(object()) == at_bar
    assert fallback.calls == 0
