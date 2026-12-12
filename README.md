<p align="center">
  <img src="site/img/icon-192.png" width="96" height="96" alt="Snoutbook app icon">
</p>

<h1 align="center">Snoutbook</h1>

<p align="center">A notebook for the dogs on your street.</p>

<p align="center">
  <a href="https://snoutbook.in">snoutbook.in</a> ·
  <a href="https://testflight.apple.com/join/HjDJWQXC">Join the iPhone beta</a> ·
  <a href="docs/INDEX.md">Docs</a>
</p>

Snoutbook gives dogs, especially India's community dogs, a page of their own. Point your phone at a dog to find its page, or start one if nobody has met it yet. People who look out for the same dogs can then find them again, see where they've been met, and talk about them.

<p align="center">
  <img src="site/img/shots/mydogs.webp" width="240" alt="My dogs screen">
  <img src="site/img/shots/map.webp" width="240" alt="Map of dogs nearby">
  <img src="site/img/shots/board.webp" width="240" alt="The board and your rank">
</p>

## What the app does

- **Scan a dog.** Take a photo where you are, and the app offers the registered dogs pinned nearby, nearest first, with "None of these" beside them. Pick the dog you've met, or add it as a new one.
- **Add a dog.** Photos first, then a name and details such as sex, age, temperament, ear notch and collar, and where you met it.
- **My dogs.** The dogs you've added, with editing, archiving and deleting.
- **Near you and the map.** Dogs pinned around you, nearest first. The map still opens if location is off.
- **Dog pages.** Photos, an estimated breed with safe-interaction advice, and comments. Comments come with report, block and delete-your-own.
- **You.** Points and a board for the people who meet and add dogs, notification settings, and account deletion.
- **Accounts.** Sign in with Apple, Google or email. There's no guest mode.

What Version 1 does and doesn't include is fixed in [docs/01-product/scope-v1.md](docs/01-product/scope-v1.md).

## How it's built

| Part | What it is | Where |
|---|---|---|
| App | Flutter, for iOS and Android | [`app/`](app) |
| Backend | Supabase: Postgres with row-level security, Auth and Storage | [`supabase/`](supabase) |
| AI service | Python and FastAPI. It checks each photo for a dog, estimates the breed, and keeps image embeddings of registered dogs in a FAISS index. In the current app, scans offer dogs by location, and image matching is switched off | [`ai-service/`](ai-service) |
| AI hosting | The service runs in Docker on a home server ("berry"), with a copy on [Modal](https://modal.com) as the fallback. Modal also runs the scheduled upkeep jobs | [`deploy/berry/`](deploy/berry), [`deploy/modal/`](deploy/modal) |
| Website | Static HTML and CSS on Vercel, with no build step | [`site/`](site) |

The app moved from Firebase to Supabase in December 2026. The Firebase rules and config that are still in the repo stay read-only until the old projects are deleted.

## Repository layout

```
app/           Flutter app (lib/, test/, integration_test/)
ai-service/    FastAPI identification service and its tests
supabase/      Migrations, database tests and email templates
deploy/        How the AI service and jobs run on berry and Modal
site/          snoutbook.in
tools/         Scripts: database updates, App Store signing, icons, rule tests
docs/          Product, architecture, AI, planning and tracking docs
.github/       CI and the hand-started release workflows
```

The docs are the source of truth for decisions and current status. Start with [docs/INDEX.md](docs/INDEX.md). Where things stand right now is in [docs/07-tracking/dashboard.md](docs/07-tracking/dashboard.md).

## Running it locally

### App

You'll need Flutter **3.44.6**, the pinned version. Newer versions fail `flutter analyze`.

```bash
cd app
flutter pub get
flutter run \
  --dart-define=BACKEND=supabase \
  --dart-define=SUPABASE_URL=<your Supabase project URL> \
  --dart-define=SUPABASE_ANON_KEY=<its publishable key> \
  --dart-define=AI_BASE_URL=http://localhost:8000
```

For a phone on your network, point `AI_BASE_URL` at your computer's LAN address. The Android emulator reaches your computer at `10.0.2.2`. More setup notes are in [docs/04-engineering/onboarding.md](docs/04-engineering/onboarding.md).

### AI service

You'll need Python 3.11. By default the service runs in stub mode, which returns shaped answers without loading any models.

```bash
cd ai-service
python -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
cp .env.example .env
uvicorn app.main:app --reload
# GET http://localhost:8000/v1/healthz
```

To use the real models, see [ai-service/README.md](ai-service/README.md).

### Database

With the [Supabase CLI](https://supabase.com/docs/guides/local-development) and Docker installed:

```bash
supabase start      # local Postgres, Auth and Storage with every migration applied
supabase test db    # the database tests in supabase/tests
```

## Tests

| What | Command | Run from |
|---|---|---|
| App | `flutter analyze lib test integration_test test_driver` then `flutter test` | `app/` |
| AI service | `ruff check . && mypy app && python -m pytest -q` | `ai-service/` |
| Database | `supabase test db` and `supabase db lint --level error` | repo root |
| Modal jobs | `python -m pytest -q` | `deploy/modal/` |

CI runs these on every pull request, and on every push to `main` and `build/*`.

## Releases and deploys

These workflows release or deploy only when started by hand from the Actions tab. Those runs use the protected `release` environment, so each one waits for the owner's approval.

| Workflow | What it does |
|---|---|
| **iOS TestFlight** | Builds, signs and uploads the iPhone app to App Store Connect, with no Mac involved |
| **Android release** | Builds the signed Android app |
| **Modal deploy** | Tests and deploys the AI service and the upkeep jobs to Modal, then checks they're healthy |
| **Database update** | Lists the migrations that aren't live yet, and applies them if you turn on "apply" |
| **Berry deploy** | Asks berry to build and start a commit. Berry checks for requests every 5 minutes and doesn't need any open ports |

Start release builds from `main`.

## Beta

The iPhone beta is open on TestFlight: [join it here](https://testflight.apple.com/join/HjDJWQXC). Feedback sent from TestFlight goes straight to us, and so does anything sent through [snoutbook.in/support](https://snoutbook.in/support).

## Security

To report a security problem, email support@snoutbook.in rather than opening a public issue. How the app is secured is described in [docs/02-architecture/security.md](docs/02-architecture/security.md).
