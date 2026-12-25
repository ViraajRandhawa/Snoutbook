# 2026-12-25 (001) — What a first-time user hits (sb47)

The job: list every screen and its states (empty, slow, offline, refused, large text, long names), find what nobody had tested,
prove it with a failing test, fix it. The screens were drawn in widget tests at 320x568, 390x844 and a tablet, at normal and
200 % text, light and dark, and the pictures were looked at.

- **No signal (#262, #267, #271).** Requests on a dead signal now end. My dogs, a dog's page and its comments say at once that they
  couldn't load; they had shown grey blocks for almost two minutes. Try again on My dogs did nothing. Place search blamed the
  place's name when the phone was offline.
- **Near you and the board (#263, #279, #295).** Allowed but no position yet asked for a permission that was already given. A failed
  load read as "no dogs near you". "Seen yesterday" goes by the calendar.
- **Large text (#264, #269, #290, #295).** Buttons that were off the screen or under something: Finishing setup, a planned walk, the
  camera pages when the camera is refused. Words that were cut or broken.
- **Set a password (#269)** has a way out: Sign out.
- **Screen readers (#265).** Comment actions, the photo strip, and targets under 44 pt.
- **Scan limit (#277).** A scan refused for being over the limit says why. **Sightings to review (#300)** has a Try again.

Worth remembering:

- **Riverpod runs a failed read ten times more and calls it loading meanwhile.** A page that only shows `error` stays grey until
  the retries end. Use `.told` (`core/state/told.dart`) for what the person sees.
- **A test that turns the retries off hides that bug.** And a provider left without a fake throws an exception that is
  retried in the middle of a build: give it a fake, or let it throw an `Error`, which is never retried.
- **Look at the picture after the fix too.** On the camera page the tests passed while a button still lay under another one.

Not done here: nothing built or deployed, nothing tried on a real phone or against the live server. At the time of writing
everything above is merged except #290 and #300, which are approved. Left as they are: the letters in the intro drawing are cut at 200 %, "KEY" touches its photo in the camera
at 200 %, and an app killed while a dog is being added loses the form.
