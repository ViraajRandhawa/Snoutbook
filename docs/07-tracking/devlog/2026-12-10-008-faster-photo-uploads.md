# 2026-12-10 (008) — faster photo uploads (sb33)

Vortex: adding photos to a new dog took "REALLY long" (build 3331). Measured, then fixed the biggest part.

- **Phone, the biggest part.** A photo from the system picker (and the scan gallery, the Edit sheet, the image_picker
  camera) arrived full size: iOS turns the HEIC into a quality-100 JPEG of 12-48 MP, then `normalizeImage` decoded it in
  pure Dart. Timed on CI (x86): 48 MP 5.1 s, 24 MP 2.7 s, 12 MP 1.4 s, a 2048 px photo 0.6 s. On berry the PUTs one
  phone sent on one connection were 4-10 s apart. The picker is now asked for at most 2048 px (`kPickEdge`, the album
  page's size already): no quality setting, so `normalizeImage` still does the one resize and encode (BUG-014). The
  picker keeps EXIF when it shrinks (read in image_picker_ios 0.8.13+6 and image_picker_android 0.8.13+19), so the
  place is still read before it is stripped. The hero thumbnail's second decode is ~0.1 s; left alone.
- **Uploads one at a time.** berry's LoadGuard runs one model and queues one more; a third request gets 503
  SERVER_BUSY. Photos now arrive faster, so the early-upload queue sends them one after another (berry checks them
  one at a time anyway). Register's own upload loop was already sequential.
- **berry.** The explicit-photo model took 1.5-1.8 s a photo with the subfix job running and 0.6-0.8 s with it paused
  (measured in the container, 1280 px photo): subfix (nice 19) makes uploads and breed ~2.5x slower. Reported to
  General; the idle gate is not this repo's. `PUT /v1/dogs/.../photos` and `/v1/images/check` now log a timing line
  (receive, check, guard = wait + model, model, store, bytes).

Not run on a phone: the picker sizes and EXIF are read from the plugin source, the timings are CI's, not an iPhone's.
