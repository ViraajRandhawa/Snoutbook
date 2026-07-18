# PawID AI service container (ADR-0013: Cloud Run, CPU-only, weights baked in).
# Layers are ordered coarse→fine so a code edit rebuilds only the last steps:
#   base → pip deps (busts on requirements.txt) → [weights] → app code.
# The same image runs locally via `docker run` — the VM fallback insurance
# ADR-0013 relies on. Build/deploy commands: docs/06-operations/deployment.md.

FROM python:3.11-slim AS runtime

# CPU-only PyTorch wheels come from PyTorch's own index. It is unused until the
# model stack (torch/torchvision/faiss-cpu/Pillow) joins requirements at
# F-008/F-010; wiring it now keeps that a one-line change with correct wheels.
ARG TORCH_INDEX_URL=https://download.pytorch.org/whl/cpu
ENV PIP_EXTRA_INDEX_URL=${TORCH_INDEX_URL} \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    # Cloud Run injects PORT; default matches its convention for local runs.
    PORT=8080

WORKDIR /app

# --- Dependency layer (cached until requirements.txt changes) ---
COPY requirements.txt ./
RUN pip install -r requirements.txt

# --- Model weights (F-008/F-010) ---
# Weights are baked into the image at build time (ADR-0013), not downloaded at
# cold start. The download step lands with the first real model:
#   COPY app/models/download_weights.py ./app/models/download_weights.py
#   RUN python -m app.models.download_weights
# Kept as a documented seam so the shell image builds today.

# --- Application code (fine layer: edits don't bust deps) ---
COPY app ./app

# Run as a non-root user (defense-in-depth; Cloud Run does not require it).
RUN useradd --create-home --uid 10001 appuser
USER appuser

EXPOSE 8080

# Bind to Cloud Run's $PORT. One worker: concurrency is handled by Cloud Run
# spawning instances (ADR-0013, concurrency ~4), not in-process workers.
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]
