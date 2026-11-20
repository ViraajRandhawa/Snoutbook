"""One-off scan eval for ADR-0029 on Modal: read-only, ephemeral, capped.

    modal run deploy/modal/scan_eval.py --out <path.json>

`modal run`, never `modal deploy`: the app exists only while the run lasts.
Guard rails (agreed with the owner's delegate before the first run):
- the service's own image and Firebase secret (dev project), 2 cores / 3 GiB,
  a hard 20-minute function timeout, no retries;
- read-only: Firestore is streamed once into memory and every Firestore write
  method raises (ai-service/scripts/scan_eval.py); no Storage access at all;
- cost: about 2 core x 20 min at most, well inside the free monthly credit.
"""

from __future__ import annotations

import json
import pathlib
import sys

import modal

HERE = pathlib.Path(__file__).resolve().parent
if modal.is_local():
    sys.path.insert(0, str(HERE))

from snoutbook_ai import _use_firebase_secret, image  # noqa: E402

app = modal.App("snoutbook-scan-eval")


@app.function(
    image=image.add_local_python_source("snoutbook_ai"),
    secrets=[modal.Secret.from_name("snoutbook-firebase")],
    cpu=2.0,
    memory=3072,
    max_containers=1,
    timeout=20 * 60,
    retries=0,
)
def run_eval() -> dict:
    _use_firebase_secret()
    sys.path.insert(0, "/srv")
    from scripts.scan_eval import run

    from app.config import Settings

    return run(Settings())


@app.local_entrypoint()
def main(out: str = "scan_eval.json") -> None:
    result = run_eval.remote()
    pathlib.Path(out).write_text(json.dumps(result, indent=2))
    print(json.dumps({k: v for k, v in result.items() if k != "results"}, indent=2))
    print(f"full results: {out}")
