# Documentation Standards

> **Purpose:** Defines how every document in this repository is written: header block, linking, naming, tone, and status vocabulary.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Documentation Architecture](documentation-architecture.md) · [Templates](templates/)

## 1. The header block

Every document starts with a title and a quoted header block:

```markdown
# Document Title

> **Purpose:** One sentence: the single question this document answers.
> **Class:** Permanent | Stable | Living | Derived | Template · **Status:** Active | Superseded
> **Up:** [Index](../INDEX.md) · **Related:** [Doc A](path.md) · [Doc B](path.md)
```

Rules:

- **Purpose** is one sentence. If you can't write it in one sentence, the document has more than one responsibility — split it.
- **Class** comes from the [lifecycle classes](documentation-architecture.md#3-lifecycle-classes).
- **Up** points to the parent (usually the Index; sub-items point to their index, e.g. a feature points to the feature index).
- **Related** lists 1–4 documents a reader will most likely need next. Not an exhaustive list.
- ADRs, features, milestones, and devlog entries use the extended header defined in their [templates](templates/).
- **No "last updated" fields.** Git history is the timestamp authority (`git log --follow <file>`).

## 2. Linking

- Always use **relative links**: `[Data Model](../02-architecture/data-model.md)`.
- Link the **first mention** of another document's subject; don't re-link every mention.
- Link to a **section** with a heading anchor when the document is long: `data-model.md#dogs`.
- When you feel the urge to copy a table, schema, or list from another document — link to it instead. Duplication is a defect.
- IDs are written in text as `ADR-0007`, `F-011`, `BUG-002`, and linked on first mention where practical.

## 3. File and folder naming

- Folders: numbered spine `00-meta` … `08-reference`. Files: `kebab-case.md`.
- ID-bearing files carry their ID as prefix: `ADR-0007-faiss-firestore-canonical.md`, `F-011-scan-and-identify.md`, `M3-scan-and-identify.md`, `2026-07-13-001-development-os-established.md`.
- Names describe content, not history: `embedding-and-search.md`, never `new-embedding-notes-v2.md`.

## 4. Status vocabulary (defined once, used everywhere)

| Applies to | Values |
|---|---|
| Documents | `Active`, `Superseded` (by-link) |
| ADRs | `Proposed`, `Accepted`, `Rejected`, `Superseded by ADR-####` |
| Milestones & features | `Planned`, `Active`, `Done`, `Blocked`, `Deferred` |
| Tasks (checklist items) | unchecked `[ ]` / checked `[x]`; a blocked task gets `⛔ blocked by …` after its text |
| Registry rows (bugs, questions, risks, debt) | `Open`, `Mitigating` (risks only), `Resolved`, `Won't-fix` (bugs) / `Answered` (questions) / `Repaid` (debt) |
| Priority | `P1` (blocks milestone), `P2` (should have), `P3` (nice to have) |
| Complexity | `S` (≤ half a session), `M` (about a session), `L` (multiple sessions — consider splitting) |

## 5. Writing style

- Write for a developer who joins in six months with zero context. Spell out acronyms on first use per document; define domain terms in the [Glossary](glossary.md).
- Prefer tables for enumerable facts, prose for reasoning, fenced blocks for anything literal (schemas, commands, payloads).
- State decisions in the present tense ("The AI service verifies Firebase ID tokens"), reasoning in ADRs, history in the devlog. Architecture documents never contain history.
- No placeholder text. If content is unknown, add a row to [Open Questions](../07-tracking/open-questions.md) and link it.
- Diagrams: ASCII/Unicode block diagrams inline (portable, diffable). Mermaid is acceptable where a renderer is guaranteed; keep an ASCII fallback for load-bearing diagrams.

## 6. Templates

Never create an ADR, feature, milestone, devlog entry, or bug row from scratch — copy the corresponding file in [templates/](templates/) and fill every field. If a field is truly not applicable write `n/a`, don't delete it. Template changes are decisions: log them in the [Decision Log](../07-tracking/decision-log.md).

**Template links are destination-relative:** every relative link inside a template is written to resolve from the folder the copy will live in (so copied files work immediately). Consequence: the template files themselves appear to have unresolved links — by design. Link audits ([Prompt P-08](prompt-library.md#p-08--documentation-consistency-audit)) exclude `templates/`.

## 7. Quality checklist before committing documentation

- [ ] Header block present and correct (Purpose · Class · Status · Up · Related)
- [ ] All links relative and resolving
- [ ] No information duplicated from another document
- [ ] New files added to [INDEX.md](../INDEX.md) (and the relevant sub-index)
- [ ] New terms added to the [Glossary](glossary.md)
- [ ] Conventional commit message, `docs:` prefix (see [Git Workflow](../04-engineering/git-workflow.md))
