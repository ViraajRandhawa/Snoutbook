"""The erase routine lives with the AI service (ai-service/app/admin/dog_purge.py)
and the Modal purge image carries it as /root/dog_purge.py; put it on the path
the same way for the tests."""

import pathlib
import sys

sys.path.insert(
    0, str(pathlib.Path(__file__).resolve().parents[2] / "ai-service" / "app" / "admin")
)
