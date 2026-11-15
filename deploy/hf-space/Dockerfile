# Snoutbook AI service on a Hugging Face Docker Space (2026-11-16; Cloud Run went
# with the closed Google billing account). Same app and weights as
# ai-service/Dockerfile, with three Space-specific differences:
#  - Spaces run the container as uid 1000, so the weight caches live in /srv
#    (readable by anyone) instead of /root.
#  - Firebase credentials arrive as the FIREBASE_SA_JSON secret and are written
#    to a file at start; the Firebase Admin SDK finds them through
#    GOOGLE_APPLICATION_CREDENTIALS.
#  - ENV/FIREBASE_*/ACTIVE_* come from the Space's variables, not this file.
FROM python:3.11-slim

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PIP_NO_CACHE_DIR=1 \
    HF_HOME=/srv/.cache/huggingface TORCH_HOME=/srv/.cache/torch \
    XDG_CACHE_HOME=/srv/.cache

RUN apt-get update && apt-get install -y --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /srv
RUN pip install --index-url https://download.pytorch.org/whl/cpu torch==2.5.1 torchvision==0.20.1
COPY requirements.txt requirements-ml.txt ./
RUN pip install -r requirements.txt -r requirements-ml.txt
COPY app ./app
COPY scripts ./scripts

ENV ACTIVE_DETECTOR=cascade-ssdlite-frcnn-v1 ACTIVE_EMBEDDER=dinov2-s-v2 \
    ACTIVE_BREED=breed-imagenet-dogclasses-v1
RUN python -c "from app.pipeline.registry import build_detector, build_embedder, build_breed; \
build_detector('ssdlite-mnv3-v1'); build_detector('fasterrcnn-mnv3-v1'); \
build_embedder('${ACTIVE_EMBEDDER}'); build_breed('${ACTIVE_BREED}')" \
    && chmod -R a+rX /srv

ENV ENV=dev STUB_PIPELINE=false AUTH_ENABLED=true PIPELINE_VERSION=2026-07-e PORT=8080
EXPOSE 8080
CMD ["sh", "-c", "if [ -n \"$FIREBASE_SA_JSON\" ]; then umask 077; printf '%s' \"$FIREBASE_SA_JSON\" > /tmp/firebase-sa.json; export GOOGLE_APPLICATION_CREDENTIALS=/tmp/firebase-sa.json; fi; exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]
