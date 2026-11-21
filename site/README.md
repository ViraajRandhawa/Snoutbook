# site/ — snoutbook.in

The public website: home, `/privacy`, `/terms`, `/support`, `/delete-account`. Plain static HTML and CSS,
no build step, no JavaScript, no third-party requests (fonts are self-hosted). Hosted on Vercel, project
`snoutbook-site` (team `vortex-s-projects3`), with **Root Directory = `site`** and no framework.

| File | What |
|---|---|
| `*.html` | One file per page. The header and footer are repeated in each; change all six together. |
| `style.css` | Tokens copied from `app/lib/core/theme/snout_tokens.dart` + `notebook_type.dart` (light and dark via `prefers-color-scheme`). Keep them in step with the app. |
| `fonts/` | IBM Plex Sans/Mono and Instrument Serif, subset to Latin with `pyftsubset … --flavor=woff2` from `app/assets/google_fonts/`. SIL OFL 1.1; the licences sit beside them. |
| `img/` | Icons resized from the iOS app icon (`Icon-App-1024x1024@1x.png`); `og.png` is the 1200×630 share card. |
| `vercel.json` | `cleanUrls` (so `/privacy` serves `privacy.html`), security headers (CSP allows only same-origin, no scripts), and 301s from the old `*.html` URLs. |

**The phone pictures on the home page are drawn in HTML/CSS from the design, not screenshots.** Replace
them with real screenshots (or widget goldens) when there are some; never with botcam output.

**Legal text.** `privacy.html` (Privacy Policy) and `terms.html` (Terms of Service) are the canonical,
published policy; `docs/06-operations/store-submission/privacy-policy.md` only points here. They are formal
documents (numbered clauses, defined terms, no second-person chat), rewritten for round 5 and checked against
the app as built. The in-app legal text (age gate, comment rules sheet, settings links) must match them in
substance. When the app's data handling changes, change these pages and their "Last updated" date in the same
PR, and bump the effective date if publication slips. Addresses: hello@, support@, privacy@, reports@,
grievance@snoutbook.in.

Preview locally: `python3 -m http.server --directory site` (clean URLs only work on Vercel; use `/privacy.html`).
