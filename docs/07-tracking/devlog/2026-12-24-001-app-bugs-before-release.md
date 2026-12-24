# 2026-12-24 (001) — App bugs before the public release (sb44)

Vortex is testing TestFlight build 5312, and these fixes go into the next one. The job: settle the old open bugs, make a
flaky test reliable, and look for bugs in Add dog, scanning, accounts and notifications.

- **Old bugs (#248).** All 11 rows still open in [bugs.md](../bugs.md) were checked against today's code. Two were still
  real and small enough to fix: BUG-015 (#240) and the rest of BUG-038 (#245). BUG-021 stays open.
- **Add dog (#241).** A slow save could wipe the form of the next dog, and a cancelled scan came back in a new form.
- **Notifications (#242).** "Near you" notifications stopped after the phone got a new push token, and a switch turned off
  during a sync could stay on.
- **Names (#243, #252).** A second phone put an old name back. A username saved after its sheet was
  closed did not show.
- **Comments (#244).** Trying again after a lost answer posted the comment twice.
- **Texts (#256).** The intro, the sign-in screen and two photo dialogs no longer promise matching, which is off.
- **Flaky test (#239)** in the photo upload queue now runs on a fake clock. **Old GitHub name (#238)** replaced in two files.

Each fix was pushed after its failing test, so CI shows the test fail and then pass. The reviews found more than the tests did:
first versions of the notification, name and comment fixes had gaps of their own. The one worth remembering: renewing the
Supabase session just to read fresh data can sign the person out (a rate limit is enough). Use `getUser()`, which only reads.

Not done here: nothing merged, built or deployed, and nothing tried on a phone. The database functions behind these screens
were read only where a fix touched them; server security is sb45's part.
