# site/ — snoutbook.in

The public website: home, `/privacy`, `/terms`, `/support`, `/delete-account`. Plain static HTML and CSS,
no build step, no JavaScript, no third-party requests (fonts are self-hosted). Hosted on Vercel, project
`snoutbook-site` (team `vortex-s-projects3`), with **Root Directory = `site`** and no framework.

| File | What |
|---|---|
| `*.html` | One file per page. The header and footer are repeated in each; change all six together. |
| `style.css` | Tokens copied from `app/lib/core/theme/snout_tokens.dart` + `notebook_type.dart` (light and dark via `prefers-color-scheme`), round 8 palette: highlighter / tomato / mint as fills with ink text, `--*-ink` variants for text on paper. Keep them in step with the app. All motion is CSS (the CSP allows no script) and sits inside `@media (prefers-reduced-motion: no-preference)`; the scroll-in drops use `animation-timeline: view()` under `@supports`, so older browsers show everything still. |
| `fonts/` | IBM Plex Sans/Mono and Instrument Serif, subset to Latin with `pyftsubset … --flavor=woff2` from `app/assets/google_fonts/`. SIL OFL 1.1; the licences sit beside them. |
| `img/` | Icons resized from the iOS app icon (`Icon-App-1024x1024@1x.png`); `og.png` is the 1200×630 share card. |
| `img/shots/` | The app's screens on the home page, WebP. Real screenshots only (never mockups, never botcam). |
| `vercel.json` | `cleanUrls` (so `/privacy` serves `privacy.html`), security headers (CSP allows only same-origin, no scripts), and 301s from the old `*.html` URLs. |

**Screenshots.** Taken on an iPhone simulator by the iOS TestFlight workflow when it is started with
`shots` on (`app/integration_test/site_shots_test.dart`, run by `.github/scripts/site-shots.sh`): fake
repositories, six of the app's own dogs with metadata-free photos (`app/integration_test/site_dogs.dart`,
made by `.github/scripts/site-dogs.py`), made-up names on the pack board. Download the
`snoutbook-site-shots-<build>` artifact, then for each picture used: crop the status bar off if wanted,
scale to 640 px wide and save as WebP, the light picture as `<name>.webp` and the dark one as
`<name>-dark.webp` (the page shows the one matching the visitor's light/dark setting), e.g.
`ffmpeg -i dog-light.png -vf scale=640:-2 -c:v libwebp -quality 80 img/shots/dog.webp`. Keep the `width`
and `height` attributes in `index.html` equal to the files' sizes, and keep the alt text describing what the
screen shows.

**Legal text.** `privacy.html` (Privacy Policy) and `terms.html` (Terms of Service) are the canonical,
published policy; `docs/06-operations/store-submission/privacy-policy.md` only points here. They are formal
documents (numbered clauses, defined terms, no second-person chat), rewritten for round 5 and checked against
the app as built. The in-app legal text (age gate, comment rules sheet, settings links) must match them in
substance. When the app's data handling changes, change these pages and their "Last updated" date in the same
PR, and bump the effective date if publication slips. Addresses: hello@, support@, privacy@, reports@,
grievance@snoutbook.in.

Preview locally: `python3 -m http.server --directory site` (clean URLs only work on Vercel; use `/privacy.html`).
