# Snoutbook AI service image (F007-T5). CPU-only, Cloud Run target (ADR-0013).
# Layers are ordered cheapest-changing first so rebuilds hit the cache: torch,
# then deps, then app code, then the model-weights bake. Weights are pulled at
# build time and baked in (Model Registry) so cold start loads them from disk.
FROM python:3.11-slim AS runtime

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1

# libgomp1: OpenMP runtime needed by faiss-cpu / torch on slim.
RUN apt-get update \
    && apt-get install -y --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /srv

# 1) CPU torch — the largest, least-frequently-changing layer.
RUN pip install --index-url https://download.pytorch.org/whl/cpu \
    torch==2.5.1 torchvision==0.20.1

# 2) The rest of the runtime deps (torch-free + ML).
COPY requirements.txt requirements-ml.txt ./
RUN pip install -r requirements.txt -r requirements-ml.txt

# 3) Application code.
COPY app ./app
COPY scripts ./scripts

# 4) Bake the active model weights into the image (no cold-start download).
#    ACTIVE_* here select what to prefetch; override at deploy after the bake-off.
ENV ACTIVE_DETECTOR=cascade-ssdlite-frcnn-v1 \
    ACTIVE_EMBEDDER=dinov2-s-v2 \
    ACTIVE_BREED=breed-imagenet-dogclasses-v1
# The active detector IS both models (cascade), so both sets of weights are
# required rather than merely prudent — and having both baked also makes a
# single-detector rollback a config change instead of a rebuild.
RUN python -c "from app.pipeline.registry import build_detector, build_embedder, build_breed; \
build_detector('ssdlite-mnv3-v1'); build_detector('fasterrcnn-mnv3-v1'); \
build_embedder('${ACTIVE_EMBEDDER}'); build_breed('${ACTIVE_BREED}')"

# 5) Runtime configuration. STUB_PIPELINE=false loads real models; AUTH_ENABLED
#    verifies Firebase tokens. PIPELINE_VERSION bumps when any ACTIVE_* changes.
#    2026-07-b -> 2026-07-c: no model changed, but `score` did — it is now the
#    raw cosine rather than the soft-signal-adjusted value (BUG-012/013), and
#    bands read it. A response field changing meaning is exactly what a version
#    in every response is for, even though ADR-0015 only names model/mapping/
#    preprocessing changes.
#    2026-07-c -> 2026-07-d: ACTIVE_DETECTOR ssdlite-mnv3-v1 -> fasterrcnn-mnv3-v1
#    (BUG-029 — ssdlite detected a dog in 0 of 32 photographs of black-coated
#    dogs, and rejected 75% of all photos before ranking). **A detector change
#    moves the bounding box, therefore the gate's crop, therefore every
#    embedding** — the BUG-007/008 mechanism. Deploying this image without
#    re-running scripts/backfill_embeddings.py leaves every stored vector
#    incomparable with fresh scans, which presents as recognition silently
#    getting worse. Deploy and backfill are one operation, not two.
#    2026-07-d -> 2026-07-e: ACTIVE_DETECTOR fasterrcnn-mnv3-v1 ->
#    cascade-ssdlite-frcnn-v1 (BUG-031). FasterRCNN fixed the black-dog
#    blindness but *regressed* on resting dogs on sand — a sharp, well-lit
#    Indian Pariah dog asleep in the sun went 0.983 -> 0.064, which is the
#    target population in its most characteristic pose. The two models fail on
#    different photographs, so the shipping detector runs SSDLite and only asks
#    FasterRCNN when SSDLite finds nothing. Measured on the same 126-photo set:
#    103 of 124 photos clear the gate, against 74 (SSDLite) and 99 (FasterRCNN).
#    Same re-embed obligation as above — and this time with --refresh-breed.
ENV ENV=prod \
    STUB_PIPELINE=false \
    AUTH_ENABLED=true \
    PIPELINE_VERSION=2026-07-e \
    PORT=8080

EXPOSE 8080
# Cloud Run injects $PORT; single worker (one model set per instance, ADR-0013).
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]
