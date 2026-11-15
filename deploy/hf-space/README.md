---
title: Snoutbook AI
emoji: 🐕
colorFrom: indigo
colorTo: yellow
sdk: docker
app_port: 8080
pinned: false
license: apache-2.0
short_description: Dog recognition API for the Snoutbook app
---

The recognition service behind the Snoutbook iPhone app (DINOv2 ViT-S/14 embeddings, an
SSDLite → Faster R-CNN detector cascade and a MobileNetV3 breed estimate). Every route
except the health check needs a Firebase ID token from the app, so this page has nothing
to show in a browser. Source: `ai-service/` in the app's repository; deploy notes in
`deploy/hf-space/DEPLOY.md` there.
