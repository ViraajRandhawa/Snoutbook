# Bug row template

> **Purpose:** The canonical shape of a row in the bug registry.
> **Class:** Template · **Status:** Active
> **Up:** [Index](../../INDEX.md) · **Related:** [bugs.md](../../07-tracking/bugs.md) · [Testing Strategy](../../04-engineering/testing-strategy.md)

Bugs are **rows in [bugs.md](../../07-tracking/bugs.md)**, not separate files (see [Documentation Architecture §5](../documentation-architecture.md#5-identifiers-and-naming)). Copy this row into the table and fill it:

```markdown
| BUG-### | <one-line symptom> | S1/S2/S3 | Open | <area: app/ai/backend> | <YYYY-MM-DD> | — |
```

Columns: **ID · Symptom · Severity · Status · Area · Found · Resolution**

For any bug needing more than one line (repro steps, investigation notes), add a subsection under the registry's "Details" heading:

```markdown
### BUG-###

- **Repro:** <numbered steps, device/emulator, account state>
- **Expected / actual:** …
- **Notes:** <investigation trail>
- **Fix:** <commit/PR + regression test reference> (fill when resolved)
```

Severity scale:

| Severity | Meaning | Policy |
|---|---|---|
| **S1** | Blocks the core loop (register/scan/identify) or corrupts data | Fix before any other work |
| **S2** | Feature broken but core loop intact; workaround exists | Fix within the current milestone |
| **S3** | Cosmetic, edge case, papercut | Fix opportunistically; may become Won't-fix with reason |

Status values: `Open`, `Resolved`, `Won't-fix (reason)`. Every resolved S1/S2 bug requires a regression test per the [Testing Strategy](../../04-engineering/testing-strategy.md).
