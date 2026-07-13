# PawID AI Service

FastAPI service for dog identification. **Walking skeleton (F001-T5):** app
factory, config, and `GET /v1/healthz`. The detection/breed/embedder pipeline,
FAISS search, and Firebase Admin wiring arrive at **M2** — see the
[planned shape](../docs/04-engineering/repository-structure.md#ai-service-planned-shape)
and the [API contract](../docs/02-architecture/api-spec.md).

## Run locally (Windows)

```powershell
cd ai-service
python -m venv .venv ; .\.venv\Scripts\Activate.ps1   # Python 3.11 (see onboarding for the `py -3.11` snag)
pip install -r requirements.txt
copy .env.example .env                                 # defaults run as-is; edit for Firebase later
uvicorn app.main:app --reload
```

Then `GET http://localhost:8000/v1/healthz` → `{"status":"ok", ...}`.
The Android emulator reaches this at `http://10.0.2.2:8000`; a physical iOS
device reaches your machine over the LAN (see onboarding).

## Toolchain gates

```powershell
ruff check . ; ruff format --check . ; mypy app tests ; pytest
```

Full setup and troubleshooting: [Onboarding](../docs/04-engineering/onboarding.md).
