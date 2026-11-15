# 2026-11-16 · Session 001 — Launch compliance (Snoutbook 5)

> **Objective:** Find every legal and store rule that applies to publishing Snoutbook and running it in India, read each one from its primary source, and bring the privacy policy, terms and submission docs in line (owner's brief: "all our other formalities straight ... safely growing it without any legal trouble").

**Outcome:** [launch-compliance.md](../../06-operations/store-submission/launch-compliance.md) lists 38 requirements, each with its source, status and owner. The privacy policy was rewritten, and the terms of use and community rules were written for the first time. Both have site pages (`site/privacy.html` and `site/terms.html`, generated from the Markdown). The support and delete-account pages, data declarations and both runbooks were updated. Docs only; nothing was published, deployed or filed.

---

## What the sources said that we didn't know

- **IT Rules 2021, amended 10 Feb 2026:** a Grievance Officer must be named by **name**; complaints get an acknowledgement within 24 h and a resolution within **7 days** (was 15); removal requests about unlawful content are due within **36 h** (was 72); intimate-image complaints within **2 h**; court or government orders within **3 h**.
- **DPDP Rules 2025** (gazette 13 Nov 2025): the duties that matter start about **13 May 2027**. A child is anyone **under 18**, and their data needs a parent's verified consent. Logs must be kept **1 year**. A breach must be reported to each user and to the Board (72 h for the full report).
- **Apple 5.1.1(i)** requires a privacy-policy link **inside the app**. Snoutbook has none. This is the one store blocker this session found.
- **Apple 1.2** has no "24 hours" in its text; the 24 h in our docs is our own target.
- **Apple coarse location** means coarser than 3 decimal places (~111 m), so the map's ~150 m street pins are still coarse. They must never get finer.
- **`BVRA/MegaDescriptor-T-224`**, registered in `ai-service` but not active, is **CC-BY-NC-4.0**. The active models are Apache-2.0.
- **The old site still describes Paw Pack chat** (privacy and delete-account pages).

## Decisions taken (all reversible, flagged for the owner)

- **18+ only** in the policy and terms. Checking a parent's identity under DPDP isn't workable for one person. Needs an "I'm 18 or older" step in the app.
- **The Grievance Officer defaults to Viraaj Randhawa** with the existing contact email.
- **Scan history is removed from the policy.** Nothing stores scans.
- **The 2026-11-16 site pages wait for the map to ship**, because they describe it.

## Owner's rulings (later the same day)

Vortex ruled through General: **18+ only**, **non-trader** for the EU DSA, **own name** for now, and the Grievance Officer is **Viraaj Randhawa with a new dedicated inbox**. The inbox doesn't exist yet, so the grievance and data-rights contact is the placeholder `grievance.tbd@snoutbook.invalid` everywhere; general support and deletion keep the existing address. The in-app code (Settings links, 18+ tick, yearly comment-rules re-acceptance, reports `expireAt`, the CC-BY-NC note) moved to sb5 on `feat/legal-in-app`.

## Not done, and why

- **Code changes** are listed for General and Snoutbook 6 in launch-compliance (rows 2, 4, 7, 12, 16, 17, 21, 26, 29–31, 33, 37). sb5 doesn't own app code.
- **IP India and USPTO trademark searches** need a captcha. The SNOUTID record and the map-offence statute were not opened; both are marked "not verified".
- **Publishing the site** to `pawid-site` is Vortex's step.
