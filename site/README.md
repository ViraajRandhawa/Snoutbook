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

**Legal text.** `privacy.html` and `terms.html` are the published policy. They were rebuilt from
`docs/06-operations/store-submission/{privacy-policy,terms-of-use}.md` (PR #13 versions) and updated for
round 3: scan location cells (camera and gallery EXIF), lasting map pins (ADR-0028), the pack board
(ADR-0031), archive / delete for good (ADR-0030), photos in Firestore (ADR-0024) and the recognition
service on Modal. When the app's data handling changes, change these pages and the effective date in the
same PR. Addresses: hello@, support@, privacy@, reports@, grievance@snoutbook.in.

Preview locally: `python3 -m http.server --directory site` (clean URLs only work on Vercel; use `/privacy.html`).
