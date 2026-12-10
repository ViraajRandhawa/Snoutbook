# 2026-12-10 (007) — dog photos are edited in the Edit sheet

Vortex asked that adding and removing photos be part of editing a dog, not separate buttons on the page.

- The dog page's gallery is view only. The Edit sheet has a PHOTOS strip (`photo_editor.dart`): add from camera or
  library; tap a photo to frame it, make it the key photo or remove it. Photo changes save at once.
- Found on the way: Supabase photos carry no inline copy, so "Make key" and "Frame" never showed there and the key
  photo could not be removed. The editor now fetches the bytes from the public bucket.
- Reordering was left out: photos are ordered by upload time and there is no position column.
- Built on the photo-safety branch (#97), whose upload call and refusal messages it keeps.

Not run on a device or against hosted; widget tests only.
