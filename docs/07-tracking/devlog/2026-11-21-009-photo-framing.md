# 2026-11-21 · Session 009: Frame any photo

> **Objective:** Round 5, Snoutbook 2 ("photos and Add Dog"). Portrait frames, a framer that shows the real crop, framing any photo with the key photo as a separate choice, a better-looking Add Dog, and the Add Dog tab reset.

**Outcome:** Branch `feat/photo-framing` (PR into `build/round5`). `firestore.rules` gains a `crop` field on photo docs and a crop-only update, and **must be deployed before the build ships**. No deploys and no Firestore writes from this session. CI is the only compile and test check (no Flutter on berry).

---

## What changed

- **Why portrait looked landscape:** the framer already made 3:4 frames for portrait photos (`KeyFrame.aspectFor`). The profile gallery was a fixed 260 pt, full-width box, so it cover-cropped every photo to landscape again. The wizard tiles were square.
- **The framer** (`core/widgets/key_photo_framer.dart`): rewritten without `InteractiveViewer`.
  - A fixed window at the profile's aspect (4:3 or 3:4). The whole photo stays visible around it, dimmed, and the window has a light edge.
  - Pan and pinch about the fingers, 1–4×. The photo always covers the window.
  - The sheet no longer drags, so a drag always moves the photo. Title "Frame the photo"; one line of help.
- **Data** (`data/dogs/`):
  - `DogPhotoDoc.frame` comes from the photo doc's `crop`.
  - `DogDraft.photoFrames` gives one frame per photo, key first. `registerDog` writes `crop` on every photo doc.
  - `setKeyPhoto` also writes the photo's `crop`. New `setPhotoFrame` re-frames any photo.
- **Wizard** (`register_wizard_controller.dart`):
  - `frames` holds one frame per photo. `frameOf`, `defaultFrameOf` (centred on the face) and `setFrame` work on any photo.
  - Changing the key photo keeps every frame. Removing a photo removes its frame.
  - `resetAddDog(ref)` is the tab-reset entry point.
- **Profile** (`dog_profile_screen.dart`):
  - Each gallery photo is drawn at its own frame's shape, in a 340 pt band.
  - Registrant buttons are "Frame" (any photo; on the key photo it also re-cuts the hero) and "Make key" (keeps the photo's frame, no framer). The buttons wrap.
- **Add Dog look** (`register_screen.dart`): same three steps, same buttons.
  - The title is "Add a dog". Under it, a notebook step track (done steps ticked, the current one highlighted) and a short heading for each step.
  - Photos: empty state is an album page with photo corners. Once there are photos, the key photo is taped in at its frame's shape. Under it, a grid where tapping a photo frames it and a "Make key" strip picks the key photo.
  - Details: grouped under small-caps sections with ink rules (The basics, Where X lives, What they're like, Temperament, Notes).
  - Check: the key photo taped in, a "New entry · kind" line, then the name, the photos (key first, the order they upload in) and the ledger.
- **Rules:** photo `create` may carry `crop`, a map of exactly x, y, w, h, each 0..1 with w and h > 0. The only photo `update` is `crop`, and only by the registrant. `tools/rules_suite.js` has six new cases.

## Tests

- `key_photo_framer_test`: drag moves the frame, a portrait photo gets a portrait window with the photo drawn past it, and a pinch zooms without leaving the photo.
- `register_wizard_test`: "Make key" picks the key photo; tapping any photo frames it without changing the key; frames are saved for every photo, key first; frames survive a key change and a removal; the tab reset empties the wizard.
- `dog_profile_test`: Frame on the key photo re-cuts the hero; Frame on another photo saves only its crop (portrait 3:4); Make key needs no framer.

## Later the same session

- With #39 merged into `build/round5`: `RegisterScreen` calls `ref.onTabReset(ShellTab.addDog, () => resetAddDog(ref))`, so tapping Add dog again starts a fresh dog (widget test: another tab's reset leaves it).
- The framer opens with `showSpringSheet`. Its photo uses an eager scale recognizer, so a drag on the photo moves the photo and never the sheet (widget test).

## Open

- **Deploy `firestore.rules` before this build reaches anyone:** the old rules refuse a photo doc with `crop`, so registration would fail.
