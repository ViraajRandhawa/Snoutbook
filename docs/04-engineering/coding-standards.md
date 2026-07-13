# Coding Standards

> **Purpose:** Defines how Dart and Python code is written, formatted, organized, and reviewed in this repository.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Repository Structure](repository-structure.md) · [Errors & Logging](errors-and-logging.md) · [Testing Strategy](testing-strategy.md)

Philosophy: **boring, uniform, tool-enforced.** Style debates are settled by formatters; this document covers only what tools can't decide. Readability outranks cleverness; a reviewer six months from now is the audience ([Principle 8](../01-product/product-principles.md#8-simple-enough-to-maintain-alone)).

## Both languages

- Small units: functions do one thing; files own one concept; a file pushing ~300 lines is asking to be split.
- Names spell things out: `identifyDogFromScan`, not `procScan`. Abbreviations only for domain-established terms (`bbox`, `faiss`).
- No dead code, no commented-out code — git remembers.
- Comments state *why* and *constraints* ("Firestore limit: 1 MiB/doc"), never narrate the next line.
- All tunables (thresholds, sizes, URLs) live in config, never inline — the AI service's `config.py` and the app's config/env wiring are the only homes for magic numbers.
- TODOs in code must carry an ID: `// TODO(TD-003): …` or `# TODO(F011-T4): …` — an unlinked TODO is a lint error by convention (grep-audited via [Prompt P-08](../00-meta/prompt-library.md#p-08--documentation-consistency-audit)).

## Dart / Flutter (`app/`)

- **Format/lint:** `dart format` untouched output; `flutter_lints` base + project `analysis_options.yaml`; `flutter analyze` must be clean — warnings are errors at commit time.
- **Architecture rules** (from [Frontend](../02-architecture/frontend.md)): presentation never imports `cloud_firestore`/`firebase_*`/`http`; features never import other features; repositories return domain types, never SDK snapshot types.
- **Models:** `freezed` immutable classes + `json_serializable`; no hand-written `==`/`copyWith`.
- **Async:** every `Future` surfaced to UI flows through `AsyncValue` (Riverpod) so loading/error states exist by construction; no naked `.then()` chains; no swallowed errors (`catch` must map to app errors per [Errors & Logging](errors-and-logging.md)).
- **Widgets:** prefer small private widget classes over 200-line `build` methods; screens live in `features/<x>/presentation/`, reusable pieces in `core/widgets/` only after second use.

## Python (`ai-service/`)

- **Format/lint:** `ruff format` + `ruff check` (rules configured in `pyproject.toml`); both clean before commit.
- **Types:** full type hints on public functions; `mypy` in basic mode clean. Pydantic models define every API request/response — the FastAPI schemas *are* the [API Spec](../02-architecture/api-spec.md) made executable; a mismatch between the two is a bug in whichever changed without the other.
- **Structure:** routers thin (parse → call → respond); logic in `pipeline/`/`search/` modules; module-level singletons for models/index are created in an explicit `startup` path, never at import time (keeps tests importable without loading torch weights).
- **Errors:** raise typed exceptions from pipeline code; one exception-handler layer maps them to the [error envelope](../02-architecture/api-spec.md#error-envelope-all-non-2xx). No bare `except:`.
- **No notebooks in the repo** — experiments become scripts with argparse or they didn't happen ([Model Registry](../03-ai/model-registry.md) records results).

## Cross-cutting

- **API changes:** Pydantic model + Dart client + `api-spec.md` move in the same commit, or the commit is incomplete.
- **Secrets in code = incident:** see [Environments & Secrets](environments-and-secrets.md); even in dev.
- **Dependency additions** follow [Dependencies](dependencies.md) (license check + rationale row) before first import.
- **Review discipline (solo):** before merging non-trivial work, re-read the diff cold (or have the AI session review it) against this document + the feature's acceptance criteria — the [session workflow](../00-meta/session-workflow.md) end protocol is the checkpoint.
