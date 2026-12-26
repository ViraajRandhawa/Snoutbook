# 2026-12-26 (001) — Accessibility: what works, and what we don't claim (sb52)

The job (25 and 26 Dec, Vortex): as many accessibility features as we can, each one proven to work before it goes in. The app follows
the phone's own settings and has no switches of its own. Everything below is merged.

- **Screen readers (#287, #292, #296, #304, #307).** Every button, sheet, choice, photo and field has a name and an action. Headings
  and reading order. A scan's result, errors and waits are said by themselves.
- **Aiming by ear (#299).** The camera says where the dog is and when it is in the frame.
- **The phone's settings (#283, #310, #316).** Reduce Motion works on an iPhone. Increase Contrast gives darker words and lines.
  Words on the marker can be read at night.
- **Large text (#317, #320, #321, #326, #329).** Buttons can be reached and words are whole up to the phone's largest size. The bottom
  menu's labels stop growing before they collide, and a long press shows one large.
- **Faults found on the way (#305, #306, #330).** Edit dog asks before it drops what was typed. A pick that can't be saved says so where
  it can be seen. Dogs picked for a walk stay picked when the list is opened, and can be picked from the list.

**No VoiceOver claim in the App Store for 1.0.** The reason is in the [decision log](../decision-log.md).

Worth remembering:

- **iOS sends `reduceMotion`, not `disableAnimations`.** Only Android sends the second one, so code and tests that read just that one do
  nothing on an iPhone.
- **On an iPhone Flutter doesn't announce a field's `errorText` outside a `Form`.** The app has to say it.
- **See the test fail on the old code, and read why.** One test passed on the old code because it scrolled the page first, and one failed
  only because a loading animation never settled. Neither proved anything.
- **State that outlives its page needs its own rules.** Once the walk's picks survived the map page, four reviews found the same kind of
  fault: a dog archived, moved, made a pet or restored meanwhile, and the next person's sign-in.

Left out, with the reason:

- Dogs somewhere else, or with location off, can't be looked at without the map, and the map has no spoken name. Next version; the name is
  on `next/sb52-map-name`.
- With more than 1000 dogs in one 5 km cell, `allPinsIn` stops at 1000 without saying so. A picked dog can then leave the walk, and the
  map can miss dogs for ten minutes.
- Smart Invert also inverts photos: Flutter gives the app no way to exempt a picture.
- Where VoiceOver goes after a sheet closes was not looked at, and Apple's `performAccessibilityAudit` has not run.

Not checked: nothing was tried on a real iPhone or with VoiceOver, Voice Control, Switch Control or TalkBack. The proof is widget tests on
what the app tells the phone, plus pictures. The short VoiceOver test for Vortex is written and has not been done.
