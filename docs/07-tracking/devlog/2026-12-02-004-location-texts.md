# Devlog 2026-12-02-004: The last two location texts, and the approved listing

> **Purpose:** Records development session 004 of 2026-12-02 (the store listing and the site's Location line).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [listing copy](../../06-operations/store-submission/listing-copy.md), [pick-the-dog copy drafts](../../06-operations/store-submission/pick-the-dog-copy-draft.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-02 |
| **Session objective** | Make the store listing and the site say what the approved iOS location string says, and make `listing-copy.md` the one source for the store. |
| **Time spent** | half an hour |
| **Overall project progress** | round 6 is on `build/round6`; rules and Modal deployed by General, site and TestFlight not yet |

- Vortex said to do what was recommended, so the wording follows the approved iOS string (`app/ios/Runner/Info.plist`): the exact location isn't saved; a scan sends only a rough area of about 5 km, which isn't stored; a record of the dogs it offered, which shows roughly where you scanned, is kept for 24 hours and deleted within about a day after that.
- `listing-copy.md`, YOUR PRIVACY, first bullet: the draft's approved replacement for "Your own location and where you've been are never saved".
- `site/index.html`, Location: "Your own position and your movements are never stored" is replaced with the same points, shortened for the page.
- The approved listing and App Review notes replacements (scan bullet, the new "Play along" bullet, "You decide, not the app", the closing line, steps 3 and 4, LOCATION) are pasted into `listing-copy.md`. The LOCATION paragraph's own "the user's own location and movements are never stored" now reads "the user's exact location is never stored". The full description is 2,880 of 4,000 characters.
- Those sections, the iOS string and the site's step 2 are deleted from the drafts file, as its header asks once a text has moved.
- Still describing the old "Is it …?" scan: `site/index.html` step 3, `site/support.html` "It suggested the wrong dog", and the listing's screenshot plan, row 3. No approved text for them yet.
- Not done here: the publication-day commit (privacy dates and `kPolicyDate`), which is General's after the leftovers counts.
