# Snoutbook AI service image (F007-T5). CPU-only. Built and run on berry (ADR-0032);
# Modal builds its own image from deploy/modal/snoutbook_ai.py.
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
# berry's uplink stalls now and then; pip's 15 s read timeout failed a build.
ARG PIP_DEFAULT_TIMEOUT=120
ARG PIP_RETRIES=10
RUN pip install -r requirements.txt -r requirements-ml.txt

# 3) Application code.
COPY app ./app
COPY scripts ./scripts

# 4) Bake the active model weights into the image (no cold-start download).
#    The ACTIVE_* values come from models.env, the file Modal reads too
#    (ADR-0032). The caches live outside any home directory so the runtime
#    user (uid 1000, below) reads them, and HF_HUB_OFFLINE stops any download.
COPY models.env ./
ENV TORCH_HOME=/opt/models/torch \
    HF_HOME=/opt/models/hf
# The explicit-photo filter (ADR-0052; ACTIVE_NSFW in deploy/berry/compose.yaml,
# Modal bakes it too, ADR-0053); its loader checks the pinned sha256.
# The active detector IS both models (cascade), so both sets of weights are
# required rather than merely prudent — and having both baked also makes a
# single-detector rollback a config change instead of a rebuild.
RUN set -a && . ./models.env && set +a \
    && python -c "from app.pipeline.registry import build_detector, build_embedder, build_breed; \
build_detector('ssdlite-mnv3-v1'); build_detector('fasterrcnn-mnv3-v1'); \
build_embedder('${ACTIVE_EMBEDDER}'); build_breed('${ACTIVE_BREED}')" \
    && python -c "from app.pipeline.nsfw import MarqoNsfw384; MarqoNsfw384()" \
    && chmod -R a+rX /opt/models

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
#    The ACTIVE_* and PIPELINE_VERSION values themselves now live in models.env;
#    berry's compose passes that file as env_file.
ENV ENV=prod \
    STUB_PIPELINE=false \
    AUTH_ENABLED=true \
    HF_HUB_OFFLINE=1 \
    PORT=8080

# Non-root, and uid 1000 on purpose: the Firebase key on berry is owned by
# uid 1000, mode 600, and is never made wider (ADR-0032).
RUN useradd --uid 1000 --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin snoutbook
USER 1000

EXPOSE 8080
# Single worker (one model set per process, ADR-0013).
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT} --limit-concurrency 32 --timeout-keep-alive 120"]
