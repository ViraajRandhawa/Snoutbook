# Snoutbook AI Service

FastAPI service for dog identification. The **M2 pipeline is built** (2026-07-17):
detection + quality gate → embedding → breed estimate → FAISS search → confidence
band, behind the [API contract](../docs/02-architecture/api-spec.md). See the
[identification pipeline](../docs/03-ai/identification-pipeline.md) and the
[M2 milestone](../docs/05-planning/milestones/M2-ai-core.md).

## Two modes

- **Stub** (`STUB_PIPELINE=true`, default): endpoints return shaped fakes; no torch/
  faiss loaded. This is what the fast test gate runs.
- **Real** (`STUB_PIPELINE=false`): loads real models (needs `requirements-ml.txt`)
  in the startup path and requires `ACTIVE_*` model ids + Firebase creds.

## Run locally (Windows)

```powershell
cd ai-service
python -m venv .venv ; .\.venv\Scripts\Activate.ps1   # Python 3.11
pip install -r requirements-dev.txt                    # torch-free: runtime + tooling
copy .env.example .env                                 # defaults run in stub mode
uvicorn app.main:app --reload
```

`GET http://localhost:8000/v1/healthz` → `{"status":"ok", ...}`. Android emulator
reaches it at `http://10.0.2.2:8000`; a physical iOS device over the LAN.

### Real models (heavy)

```powershell
pip install --index-url https://download.pytorch.org/whl/cpu torch==2.5.1 torchvision==0.20.1
pip install -r requirements-ml.txt
$env:KMP_DUPLICATE_LIB_OK="TRUE"   # Windows-only: torch/faiss OpenMP clash
python scripts\smoke_pipeline.py                       # downloads a test dog, self-ID
python scripts\smoke_pipeline.py path\to\*.jpg         # your own photos (bake-off harness)
```

`scripts/smoke_pipeline.py` is also the F010-T2 bake-off harness — point it at the
`field-v1` set to measure real Indie separability (Q-003).

## Toolchain gates

```powershell
ruff check . ; ruff format --check . ; mypy app scripts ; pytest
```

The FAISS/index/integration tests skip automatically if faiss isn't installed;
they run under `requirements-dev.txt` (which includes faiss-cpu) — torch-free.

## Deploy

`Dockerfile` bakes the CPU wheels + model weights. Cloud Run deploy (F007-T6) is
recorded in [Deployment](../docs/06-operations/deployment.md) once creds exist.
Full setup: [Onboarding](../docs/04-engineering/onboarding.md).
