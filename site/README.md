# site/ — snoutbook.in

The public website: home, `/privacy`, `/terms`, `/support`, `/delete-account`, `/android`. Plain static HTML and CSS,
no build step, no third-party requests (fonts are self-hosted). Two pages have JavaScript: `/account-link`,
where the links in the account emails land ([ADR-0050](../docs/02-architecture/decisions/ADR-0050-no-guests-one-account.md)),
which talks only to Supabase Auth; and `/android` (`/beta` redirects there), the Android closed-beta waitlist, which
calls two Supabase RPCs ([Play runbook § 6.2](../docs/06-operations/store-submission/play-store-runbook.md)).
Check it on a phone viewport with `tools/android-check.mjs` (instructions at its top). Hosted on Vercel, project
`snoutbook-site` (team `vortex-s-projects3`), with **Root Directory = `site`** and no framework.

| File | What |
|---|---|
| `*.html` | One file per page. The header and footer are repeated in each; change them in every page together. |
| `style.css` | Tokens copied from `app/lib/core/theme/snout_tokens.dart` + `notebook_type.dart` (light and dark via `prefers-color-scheme`), round 8 palette: highlighter / tomato / mint as fills with ink text, `--*-ink` variants for text on paper. Keep them in step with the app. All motion is CSS (the CSP allows no script) and sits inside `@media (prefers-reduced-motion: no-preference)`; the scroll-in drops use `animation-timeline: view()` under `@supports`, so older browsers show everything still. |
| `fonts/` | IBM Plex Sans/Mono and Instrument Serif, subset to Latin with `pyftsubset … --flavor=woff2` from `app/assets/google_fonts/`. SIL OFL 1.1; the licences sit beside them. |
| `img/` | Icons resized from the iOS app icon (`Icon-App-1024x1024@1x.png`); `icon-64.png` is the header logo; `og.png` is the 1200×630 share card, rendered from `tools/og.html` (open it on a local server and screenshot at 1200×630); `og-android.png` is the same for `/android`, from `tools/og-android.html`. |
| `img/pencil/` | The app's hand-drawn edges (Pencil in `app/lib/core/widgets/notebook/pencil.dart`) as small SVGs: boxes used as 9-slice `border-image`, rules, rings, highlighter/tape bands, each with its own dark-mode colours. Made by `node tools/pencil.mjs`; edit the generator, never the SVGs. |
| `tools/` | Sources only, not deployed (`.vercelignore`). |
| `img/shots/` | The app's screens on the home page, WebP. Real screenshots only (never mockups, never botcam); drawn illustrations stay in HTML/CSS. |
| `vercel.json` | `cleanUrls` (so `/privacy` serves `privacy.html`), security headers (CSP allows only same-origin, no scripts, except `/account-link` and `/android`, which may run their own script and reach Supabase), and 301s from the old `*.html` URLs. |

**Screenshots.** `mydogs.webp`, `map.webp` and `board.webp` are real screens from Vortex's phone (the
Instagram set, 10 Dec 2026), light only, with names, places and street names blurred before export. The
three steps have no picture. More will be taken by hand on an iPhone (shot list: `teams/Snoutbook/notes/site-shots-for-vortex.md` in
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

**Deploys** go through GitHub Actions, not Vercel's Git integration: Vercel's GitHub app is installed on another account
than the one that owns this repo. [`.github/workflows/site-deploy.yml`](../.github/workflows/site-deploy.yml) ("Site
deploy") deploys production on every push to `main` that touches `site/**`, and a preview for each PR from this repo
that does (its URL is in the run summary). It needs the repository secret `VERCEL_TOKEN`, and it uploads only the
`vercel build` output of this folder, never the repo.
