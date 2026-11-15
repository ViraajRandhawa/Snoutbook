# The AI service on Hugging Face Spaces

Since 2026-11-16 the dev AI service runs on the free CPU tier of a Hugging Face Docker
Space, `vortexunwanted/snoutbook-ai` → `https://vortexunwanted-snoutbook-ai.hf.space`,
because the Google billing account closed and Cloud Run stopped with it.

- **Files on the Space:** this folder's `Dockerfile` and `README.md` (Space card), plus
  `ai-service/{requirements.txt,requirements-ml.txt,app,scripts}`. Nothing else.
- **Variables:** `ENV=dev`, `FIREBASE_PROJECT_ID=pawid-app-dev2`,
  `FIREBASE_STORAGE_BUCKET=pawid-app-dev2.firebasestorage.app`, `PIPELINE_VERSION=2026-07-e`.
- **Secret:** `FIREBASE_SA_JSON` = a JSON key for `snoutbook-ai-hf@pawid-app-dev2`, which has
  only `roles/datastore.user` (Firestore read/write). Photos are inline in Firestore while
  Storage is unavailable (TD-BETA-PHOTO), so it needs no Storage role.
- **Free tier:** 2 vCPU / 16 GB; the Space sleeps after 48 h with no requests and the
  first request after that waits for it to boot.
- **The Space is public**, so its files are readable. It holds no secrets; every route but
  `/v1/healthz` checks a Firebase ID token.
- **Redeploy:** upload the same file set again (`huggingface_hub.HfApi.upload_folder`).
