# site/ — snoutbook.in

The public website: home, `/privacy`, `/terms`, `/support`, `/delete-account`. Plain static HTML and CSS,
no build step, no third-party requests (fonts are self-hosted). One page has JavaScript: `/account-link`,
where the sign-up and password-reset emails land ([ADR-0050](../docs/02-architecture/decisions/ADR-0050-no-guests-one-account.md));
it talks only to Supabase Auth. Hosted on Vercel, project
`snoutbook-site` (team `vortex-s-projects3`), with **Root Directory = `site`** and no framework.

| File | What |
|---|---|
| `*.html` | One file per page. The header and footer are repeated in each; change all six together. |
| `style.css` | Tokens copied from `app/lib/core/theme/snout_tokens.dart` + `notebook_type.dart` (light and dark via `prefers-color-scheme`), round 8 palette: highlighter / tomato / mint as fills with ink text, `--*-ink` variants for text on paper. Keep them in step with the app. All motion is CSS (the CSP allows no script) and sits inside `@media (prefers-reduced-motion: no-preference)`; the scroll-in drops use `animation-timeline: view()` under `@supports`, so older browsers show everything still. |
| `fonts/` | IBM Plex Sans/Mono and Instrument Serif, subset to Latin with `pyftsubset … --flavor=woff2` from `app/assets/google_fonts/`. SIL OFL 1.1; the licences sit beside them. |
| `img/` | Icons resized from the iOS app icon (`Icon-App-1024x1024@1x.png`); `og.png` is the 1200×630 share card. |
| `img/shots/` | The app's screens on the home page, WebP. Real screenshots only (never mockups, never botcam); drawn illustrations stay in HTML/CSS. |
| `vercel.json` | `cleanUrls` (so `/privacy` serves `privacy.html`), security headers (CSP allows only same-origin, no scripts, except `/account-link`), and 301s from the old `*.html` URLs. |

**Screenshots.** For now only `mydogs.webp` (light) is real, from the CI simulator run of build 2462; the
pack board is drawn in HTML/CSS (`.packboard`, like the map card) and the three steps have no picture. The
rest will be taken by hand on an iPhone (shot list: `teams/Snoutbook/notes/site-shots-for-vortex.md` in
agent-teams) and added in a follow-up PR. The simulator path still exists but is unused (GitHub Actions
minutes): the iOS TestFlight workflow with `shots` on runs `app/integration_test/site_shots_test.dart` via
`.github/scripts/site-shots.sh`, with six of the app's own dogs (`app/integration_test/site_dogs.dart`, made
by `.github/scripts/site-dogs.py`). For each picture used: crop the status bar off, scale to 640 px wide and
save as WebP, the light picture as `<name>.webp` and the dark one as `<name>-dark.webp` inside a `<picture>`
with a dark `<source>` (the page shows the one matching the visitor's light/dark setting), e.g.
`ffmpeg -i dog-light.png -vf "crop=iw:ih-190:0:190,scale=640:-2" -c:v libwebp -quality 80 img/shots/dog.webp`
(190 px is the iPhone 17 Pro status bar; measure it for other phones). Keep the `width` and `height`
attributes in `index.html` equal to half the files' sizes, and keep the alt text describing what the
screen shows.

**Legal text.** `privacy.html` (Privacy Policy) and `terms.html` (Terms of Service) are the canonical,
published policy; `docs/06-operations/store-submission/privacy-policy.md` only points here. They are formal
documents (numbered clauses, defined terms, no second-person chat), rewritten for round 5 and checked against
the app as built. The in-app legal text (age gate, comment rules sheet, settings links) must match them in
substance. When the app's data handling changes, change these pages and their "Last updated" date in the same
PR, and bump the effective date if publication slips. Addresses: hello@, support@, privacy@, reports@,
grievance@snoutbook.in.

Preview locally: `python3 -m http.server --directory site` (clean URLs only work on Vercel; use `/privacy.html`).
