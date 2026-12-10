from modal_watch import is_down


def test_deployed_is_up() -> None:
    assert is_down([{"description": "snoutbook-ai", "state": "deployed"}]) is False


def test_stopped_or_missing_is_down() -> None:
    assert is_down([{"description": "snoutbook-ai", "state": "stopped"}]) is True
    assert is_down([{"description": "subfix-asr", "state": "deployed"}]) is True


def test_an_empty_list_says_nothing() -> None:
    assert is_down([]) is None
