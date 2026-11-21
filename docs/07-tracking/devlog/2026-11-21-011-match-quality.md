# 2026-11-21 · Session 011: A Labrador is never a beagle

> **Objective:** Round 5b, Snoutbook 7 ("match quality"). Vortex scanned Simba (Labrador) and was offered Fofo (beagle) three times. Find out why from measurements, then stop a plainly different breed from ever being offered, and show one row per dog.

**Outcome:** Branch `fix/match-quality` (PR into `build/round5`), [ADR-0035](../../02-architecture/decisions/ADR-0035-breed-gate-show-floor.md). AI service only: no app change, no model change, no re-index. Needs a berry rebuild + recreate and a Modal deploy (steps in the PR). No Firestore writes from this session; dev2 was read only.

---

## What was measured

All on a read-only dump of dev2, photos re-embedded and re-classified with the live models in the `snoutbook-ai:current` image (re-embedding matched the stored vectors at cosine 1.000). Evidence and scripts: `/srv/backups/tmp-test/snoutbook-ai/match/` on berry.

- **The 21:37 scan without Simba** was the old build talking to Modal before Simba was registered (his `/breed` ran at 21:34:10, his `/index` calls 21:34:40–48). The later berry scans: `high` 0.948; `mid` 0.726 with margin 0.176 and separation 0.517 (under 0.55), the "Simba 73 %" one.
- **Cosine cannot separate the two dogs.** Simba × Fofo: median 0.48, p90 0.60, max 0.64. Simba's best match among his own other photos: 0.56 / 0.73 / 0.77 / 0.77. Different-dog pairs overall: median 0.19, p90 0.46, max 0.64. Same-dog pairs: median 0.64, min 0.21. Leave-one-out top-1 is right for every query, so the embedder ranks well; the band and the extra rows were the problem.
- **The breed model can.** Fofo: beagle top-1 on all 7 photos (0.43–0.97). Simba: Labrador 0.72–0.95 on 3, indie 0.71 on one. Top-3 overlap: same dog 0.56–0.95; Simba against the Fofo dogs 0.006–0.18.
- **Fofo ×3 is three dog documents** (4sg from 11-16 with `breedLabel` beagle, EkZ and Oea from July), each by a different account; 4sg and Oea share an identical photo.
- **General's archive of EkZ and Oea set only `archivedAt`**, so `status` stayed `active` and the index kept both.

## What changed

- `ranking.py`: `breed_overlap`, `breed_gate` (returns kept rows and `GateRemoval`s), `collapse_duplicates`, and the show floor in `build_match`.
- `real.py`: gate, then collapse, then band; a `breed gate removed` log line per removal; the request log gains `top`, `breedGate`, `duplicates`.
- `config.py`: `breed_gate` (env `BREED_GATE=on|off`), `breed_gate_min_confidence` 0.60, `breed_gate_max_overlap` 0.25, `breed_gate_cosine_override` 0.80, `show_floor` 0.55, `duplicate_photo_cosine` 0.97.
- `firebase.py`: `archivedAt` set means archived whatever `status` says, for the listener and the rebuild (`archivedAt` added to the rebuild's `select`).
- `deploy/berry/compose.yaml` passes `BREED_GATE: ${SNOUTBOOK_AI_BREED_GATE:-on}`; `deploy/modal/snoutbook_ai.py` passes `BREED_GATE` from the deploying shell (default on). `PIPELINE_VERSION` 2026-11-a.
- Docs: ADR-0035 (amends ADR-0008, supersedes ADR-0020's low-band rows), Confidence & Matching, API spec, decision log.

## Tests

`tests/test_match_quality.py` (26) replays the measured numbers: the beagles removed and Simba kept, an owner label as the dog's breed, Simba's indie-looking photo not excluding him, nine indie/mixed/unsure/unknown cases never removing, the 0.80 override, overlap keeping a dog, the kill switch, Simba banding `high` once the beagles are gone, the duplicate collapse, the show floor, `archivedAt` through `dog_meta_from_doc` and the listener, and the whole pipeline with its log lines. Two older tests changed with the rule: the ADR-0020 `low`-row test now expects no row at 0.4, and the remove-dog test no longer expects a 0.4 stranger. 257 passed; ruff clean.

## Open

- After deploy, read `breed gate removed` lines for a while: a true match hidden by two confident wrong breed estimates would show there.
- Storage: billing is closed, every Storage call returns 403; General's to raise with Vortex.
