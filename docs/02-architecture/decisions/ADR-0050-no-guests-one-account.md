# ADR-0050: No guests; one account per email

> **Purpose:** Records why every person now signs in with an account, and how sign-ins that share an email become one account.
> **Class:** Permanent · **Status:** Accepted · **Amends:** [ADR-0049](ADR-0049-supabase.md) § 4 and § 8 (guests)
> **Up:** [ADR Index](README.md) · **Related:** [Cutover runbook](../../06-operations/supabase-cutover.md) · `supabase/templates/` · `site/account-link.html`

## Context

Vortex, 2026-12-10: "remove the option to sign in as a guest entirely. You have to register with your email or apple or google to sign in and if two accounts from different providers have the same email we should merge them for data integrity purposes."

Supabase Auth links sign-ins that share a **verified** email. With confirmation off (`mailer_autoconfirm: true`), an email sign-up counts as verified without proof: anyone could register another person's address first and keep access once the owner signed in with Google.

## Decision

1. **No guest sign-in.** Removed from the app on both backends, and anonymous sign-ins are off on the project. A guest session left on a phone is dropped at launch. Old Firebase guests are not claimed (their rows were deleted from Supabase on 2026-12-10).
2. **Email confirmation on.** The app answers a sign-up with "Check your email" and a resend.
3. **The email links open `snoutbook.in/account-link`**, for confirmation and password reset alike. The token is in the URL fragment and is used only when the button is pressed. Before this, the reset link on Supabase landed on the home page and did nothing.
4. **Confirming asks for the password.** GoTrue keeps the password of the first sign-up with an address, which need not be its owner's. The page sets whatever the mailbox's owner types.
5. **Linking is Supabase's own.** No app code merges accounts. `python -m app.admin.supa.merge` reports addresses held twice and merges on request.

## Behaviour (measured on GoTrue v2.199.0, the hosted version)

| Order | Result |
|---|---|
| Google, then email sign-up | No second user and no mail. "Forgot password?" sets a password on the same user; there is no separate `email` identity |
| Email (confirmed), then Google | One user with `email` and Google identities; the password still works |
| Unconfirmed email sign-up, then the owner's Google | One user, Google only; the earlier password is removed |

**Apple "Hide My Email"** gives a `@privaterelay.appleid.com` address that matches nothing else, so such a person has a separate account for each way they sign in. That is intended; the merge script takes `--any-email` if they ask.

## Consequences

- A signed-out person can only sign in or create an account. App Review guideline 5.1.1(v) says apps must not require sign-in for features that are not account-based; scanning, the map and dog pages now sit behind it. Review also needs a demo account.
- Email accounts depend on Resend (30 mails an hour).
- A build from before this ADR shows "something went wrong" on email sign-up once confirmation is on, so the setting is changed only with the new build.
