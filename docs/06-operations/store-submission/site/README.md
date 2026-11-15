# The public Snoutbook site — source

> **Purpose:** The pages both stores require to be reachable by an anonymous visitor, ready to publish. This folder is the *source*; the published copy lives in a separate **public** repo.
> **Class:** Stable (published artifact) · **Status:** Written 2026-08-01, **not yet published**
> **Up:** [Store Submission](../README.md) · **Canonical policy text:** [privacy-policy.md](../privacy-policy.md)

Four static pages, no build step, no Jekyll, no external requests:

| File | Becomes | Why a store needs it |
|---|---|---|
| `index.html` | `…/pawid-site/` | App Store Connect's **Support URL** is a required field |
| `privacy.html` | `…/pawid-site/privacy.html` | **Privacy Policy URL** — required by both stores; a 404 is a rejection |
| `terms.html` | `…/pawid-site/terms.html` | Terms of use and community rules: the user agreement the IT Rules 2021 require us to publish, and what App Review expects for user content (added 2026-11-16) |
| `delete-account.html` | `…/pawid-site/delete-account.html` | Play's **Data deletion URL**, which is required *in addition to* the in-app route |
| `style.css` | — | One stylesheet, app palette, light + dark |

## Keep the pages in step with the source

`privacy.html` and `terms.html` were generated on 2026-11-16 from [privacy-policy.md](../privacy-policy.md) and [terms-of-use.md](../terms-of-use.md); each page says so in a comment at the top. Edit the Markdown first, then carry the same change into the HTML in the same commit. `index.html` and `delete-account.html` are hand-written; they repeat a few facts (the map pin sizes, what deletion removes, the Grievance Officer), so check them too.

**Don't publish the 2026-11-16 pages before the map ships.** They describe the map. Until then, the live site keeps the August pages.

## Publish it

This repo is **private and must stay private** — it holds the whole Dev OS including the bug registry. Publish to a separate public repo:

```bash
gh repo create pawid-site --public --description "Snoutbook — support, privacy and account deletion"
cd /tmp && git clone https://github.com/<user>/pawid-site && cd pawid-site
cp <this-repo>/docs/06-operations/store-submission/site/*.html .
cp <this-repo>/docs/06-operations/store-submission/site/style.css .
touch .nojekyll          # serve the files verbatim; no Jekyll build
git add -A && git commit -m "Snoutbook public site" && git push
gh api -X POST repos/<user>/pawid-site/pages -f 'source[branch]=main' -f 'source[path]=/'
```

Pages appears at `https://<user>.github.io/pawid-site/` within a couple of minutes.

**Then check all three URLs in a private window** — signed out, on a phone. Both consoles fetch them anonymously, and "works for me" usually means "works while logged in".

## Two things to know before publishing

1. **The operator name is `Viraaj Randhawa`** — confirmed by the owner on 2026-08-07 against the Google Play Developer account, which is the only source that settles it (Play publishes that name on the listing). It previously read *Navneet Randhawa*, inherited from the repo's git author, and was wrong. Only `privacy.html` names an operator at all — `index.html` and `delete-account.html` do not — so the correction is two lines there plus [privacy-policy.md](../privacy-policy.md). A policy naming a different controller than the listing is a real compliance mismatch, not a typo.

2. **The scan-history claims were deliberately removed.** The source policy promised we delete "your scan history and scan photos" and listed *Scan history* as data we hold. Neither is true: nothing writes the `scans` collection yet (F-011-T7 is open — the only reference is the *deletion* path reading it, `account_deletion_repository.dart:100`), and `storage.rules:60` denies deletes outright. Promising to delete data we never stored is a false statement in a legal document and contradicts the Data Safety form. **When F-011-T7 lands, add both claims back** — to this site, to [privacy-policy.md](../privacy-policy.md), and to [data-declarations.md](../data-declarations.md), in the same commit.
