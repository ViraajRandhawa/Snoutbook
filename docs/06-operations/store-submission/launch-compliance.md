# Launch compliance — what the law and the stores ask of Snoutbook

> **Purpose:** One list of every legal and store rule that applies to publishing Snoutbook and running it in India, where each one stands, and who does the next step.
> **Class:** Living · **Audited:** 2026-11-16 (Snoutbook 5) against the code on `feat/notebook-theme` (f1ffcf2) and Snoutbook 6's map design (`feat/dog-map`)
> **Up:** [Store Submission](README.md) · **Related:** [App Store runbook](app-store-runbook.md) · [Data declarations](data-declarations.md) · [Privacy policy](privacy-policy.md) · [Terms of use](terms-of-use.md) · [Security](../../02-architecture/security.md)

Every source below was read on **2026-11-16** unless a row says otherwise. "Not verified" means only secondary sources were found; treat it as a lead, not a fact. This is not legal advice. If Snoutbook takes money, adds analytics or ads, or grows past a pilot, pay a lawyer to read the privacy policy and terms.

**Status:** ✅ done · ⚠️ partly done · 🔴 missing · 👤 Vortex decides or acts · 🔎 check before release
**Owner:** **code** (General, or Snoutbook 6 for the map) · **docs** (Snoutbook 5) · **Vortex**

## Sources

| Key | Source |
|---|---|
| A-GL | Apple App Review Guidelines — <https://developer.apple.com/app-store/review/guidelines/> |
| A-PD | Apple App Privacy Details — <https://developer.apple.com/app-store/app-privacy-details/> |
| A-AGE | Apple age ratings values — <https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions> |
| A-DSA | Apple EU Digital Services Act trader requirements — <https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements> |
| IT | IT (Intermediary Guidelines and Digital Media Ethics Code) Rules 2021, MeitY consolidated text "updated as on 10.02.2026" — <https://www.meity.gov.in/static/uploads/2026/02/550681ab908f8afb135b0ad42816a1c9.pdf> |
| DPDP-A | Digital Personal Data Protection Act 2023 — <https://www.meity.gov.in/static/uploads/2024/06/2bf1f0e9f04e6fb4f8fef35e82c42aa5.pdf> |
| DPDP-R | DPDP Rules 2025, G.S.R. 846(E), gazette dated 13 Nov 2025 — <https://www.meity.gov.in/static/uploads/2025/11/53450e6e5dc0bfa85ebd78686cadad39.pdf> (PIB backgrounder: <https://www.pib.gov.in/PressReleasePage.aspx?PRID=2190655>) |
| ABC | Animal Birth Control Rules 2023, G.S.R. 193(E) — PIB <https://www.pib.gov.in/PressReleasePage.aspx?PRID=1917510> |
| OSM | <https://www.openstreetmap.org/copyright> and OSMF Attribution Guidelines <https://osmfoundation.org/wiki/Licence/Attribution_Guidelines> (page last edited 2026-09-10) |
| OFM | <https://openfreemap.org/> and <https://openfreemap.org/privacy/> (updated 2026-10-08) |
| TV | torchvision models page — <https://docs.pytorch.org/vision/stable/models.html> |

**When the DPDP Rules start (DPDP-R rule 1):** rules 1, 2 and 17–21 apply now; rule 4 (consent managers) from Nov 2026; **rules 3 and 5–16, the ones that matter to Snoutbook, from about 13 May 2027** (18 months after the gazette). The rows below get Snoutbook there early because it costs little now.

## The table

### Apple

| # | Requirement | Source | Status | What to do | Owner |
|---|---|---|---|---|---|
| 1 | **1.2 User content** must have: a filter, a way to report with "timely responses", a way to block people, and published contact details. The text gives no hour count; our own target is to act within 24 h ([security.md](../../02-architecture/security.md#user-generated-content-dog-comments)) | A-GL 1.2 | ⚠️ | Built: word filter, report comment or dog, block, comment rules with the contact email (`comment_rules_sheet.dart`). Missing: anyone is told when a report arrives. Reports sit in Firestore until someone opens the Admin console. Add a daily habit or an alert (an email when `reports/` gets a new document) | code + Vortex |
| 2 | **1.2 Terms people agree to.** Reviewers often ask for terms (an EULA) that say abuse is not tolerated, agreed to before posting. This comes from rejection notes people publish, not from the guideline text (not verified) | A-GL 1.2 | ⚠️ | Written: [terms-of-use.md](terms-of-use.md) and `site/terms.html`. The comment rules sheet already makes people tap Agree. Add a line to that sheet and to sign-in: "By continuing you agree to the Terms and Privacy Policy", with links | docs ✅ / code |
| 3 | **4.8** Google sign-in needs an equal option (Sign in with Apple) | A-GL 4.8 | ✅ | PR #7. Test on a device | code |
| 4 | **5.1.1(i)** "All apps must include a link to their privacy policy in the App Store Connect metadata field **and within the app** in an easily accessible manner." The policy must also say how long data is kept and how to delete it | A-GL 5.1.1(i) | 🔴 | The app has no link to the policy (Settings has none; grep finds no URL). Add "Privacy policy" and "Terms of use" rows to Settings opening `https://viraajrandhawa.github.io/pawid-site/privacy.html` and `terms.html`. Retention is now in the policy | code |
| 5 | **5.1.1(v)** Account deletion in the app, including revoking Sign in with Apple tokens | A-GL 5.1.1(v) | ⚠️ | Built (`account_deletion_repository.dart`). Revocation needs Firebase to hold the Apple key (runbook row 2). The map branch must delete the user's pins first (Snoutbook 6 says it does) | code |
| 6 | **5.1.2(i)** Say who data is shared with, "including with third-party AI" | A-GL 5.1.2(i) | ✅ | The policy now says photos go only to our own recognition service, which runs open-source models we host. If that service moves off Google Cloud ([BUG-042](../../07-tracking/bugs.md)), name the new host in the policy the same day | docs |
| 7 | **5.1.2 / 5.1.5** The app may not require location, and must explain the purpose | A-GL 5.1.2, 5.1.5 | ⚠️ | Location stays optional. The `NSLocationWhenInUseUsageDescription` text says "about 5 km". With the map a street dog's pin is placed to about 150 m, and the phone shows a live dot. Rewrite the string when the map ships, e.g. "Snoutbook uses your location to show nearby dogs on the map, and saves only a rough area when you register a dog. Your exact location is never saved." Same for the Settings "Your data" text, which also says "about 5 km" | code (Snoutbook 6) |
| 8 | **App Privacy labels.** Coarse location = "lower resolution than a latitude and longitude with three or more decimal places" (≈111 m) | A-PD | ⚠️ | A street pin cell is about 150 × 150 m, so it is still **coarse**, but only just. Never make pins finer than geohash-7. Labels updated in [data-declarations.md](data-declarations.md): Coarse Location (now also the map), Photos, Other user content (comments), Name, Email, User ID. Vortex enters them in App Store Connect | docs ✅ / Vortex |
| 9 | **Age rating.** New tiers 4+/9+/13+/16+/18+ (12+ is gone). User content and messaging are listed as 4+ features. New questionnaire answers were due 31 Jan 2026 | A-AGE (deadline from Apple developer news 2025-07-24, through trade press; not verified) | 👤 | Answer honestly in App Store Connect. Expect 13+ or higher because of user content. If Vortex picks the 18+ rule (row 21), choose the highest rating the form allows and say "18+" in the description | Vortex |
| 10 | **EU Digital Services Act trader status.** It must be declared even with no EU sales. An individual trader's address, phone and email are shown on EU product pages. A non-trader shows none, and EU users are told consumer law doesn't apply | A-DSA | 👤 | **Decided 2026-11-16: non-trader.** Declare it in App Store Connect when submitting | Vortex |
| 11 | **Export compliance** | A-GL / Info.plist | ✅ | `ITSAppUsesNonExemptEncryption = false` | — |
| 12 | **Privacy manifest** (`PrivacyInfo.xcprivacy`, required-reason APIs) | A-PD | ✅ / 🔎 | Ours declares UserDefaults CA92.1. The map adds MapLibre: check its pod ships its own privacy manifest, and that the merged one lists no new reason API | code (Snoutbook 6) |
| 13 | **Support and privacy URLs** that work | A-GL 1.5, 5.1.1(i) | ⚠️ | The site exists, but the published `privacy.html` still has a "Chat rooms" section and no map. Updated files are in `site/`. **Vortex copies them to the `pawid-site` repo** when the map ships | Vortex |
| 14 | **Demo account** for the reviewer ("an active demo account or fully-featured demo mode") | A-GL 2.1 | 👤 | Make a throwaway account with a password (not Google/Apple), register one dog with it, and put the login in the review notes. Don't use a real person's account | Vortex |

### India — IT Act and Intermediary Rules (applies now)

Snoutbook hosts what users post (comments, dog profiles, photos), so it is an "intermediary". It is far below the 5 million users that make a "significant" social media intermediary, so only rule 3 applies.

| # | Requirement | Source | Status | What to do | Owner |
|---|---|---|---|---|---|
| 15 | Publish rules, a privacy policy and a user agreement (3(1)(a)), and tell users not to post the listed kinds of content (3(1)(b)) | IT 3(1)(a), (b) | ✅ docs | [terms-of-use.md](terms-of-use.md) has the list in plain words. Published once Vortex copies `site/` | docs / Vortex |
| 16 | Tell users that breaking the rules can end their access (3(1)(c)), and remind them of the rules **at least once a year** (3(1)(f)) | IT 3(1)(c), (f) | ⚠️ | Terms say it. The yearly reminder needs a code change or an email. Simplest: show the comment rules sheet again 12 months after Agree | code |
| 17 | **Grievance Officer.** Publish the officer's **name** and contact and how to complain. Acknowledge within **24 h** and resolve within **7 days**. A request to remove content of a 3(1)(b) kind must be acted on within **36 h** | IT 3(2)(a) (as amended 10.02.2026) | ⚠️ / 👤 | **Decided 2026-11-16: Viraaj Randhawa, with a new dedicated inbox.** Until it exists, every copy uses the one placeholder `grievance.tbd@snoutbook.invalid` (policy, terms, `site/`, the app's `kGrievanceEmail`); replace them all in one commit. In-app row: Settings → "Grievance contact" (sb5, `feat/legal-in-app`) | Vortex (inbox) + code |
| 18 | Remove content within **3 h** of a court order or a notice from an authorised government officer | IT 3(1)(d) | 👤 | Process, not code. It is only possible if the contact inbox alerts on the phone. Turn notifications on for that address and learn how to delete a comment or dog through the Firebase console (both take under a minute) | Vortex |
| 19 | Act within **2 h** on a complaint about intimate images of a person | IT 3(2)(b) | 👤 | Same inbox alerts. Unlikely in a dog app, but the duty applies | Vortex |

### India — DPDP Act 2023 and Rules 2025 (main duties from ~13 May 2027)

| # | Requirement | Source | Status | What to do | Owner |
|---|---|---|---|---|---|
| 20 | **Notice** on its own, in plain words, listing each kind of data and why | DPDP-R 3 | ✅ docs | The privacy policy is rewritten this way. Also link it from the sign-in screen (row 2) | docs / code |
| 21 | **Children are anyone under 18.** Their data needs a parent's verifiable consent (the parent proven to be an adult, e.g. DigiLocker). No tracking of children or ads aimed at them | DPDP-A 2(f), 9; DPDP-R 10 | 🔴 / 👤 | **Decided 2026-11-16: 18+ only.** Checking a parent's identity is not workable for a one-person app. The policy and terms say 18+. The app asks for an "I'm 18 or older" tick at sign-in, stored with its time; existing accounts are asked once (sb5, `feat/legal-in-app`) | code |
| 22 | **Contact person** for data questions, shown prominently and repeated in every reply | DPDP-R 9 | ✅ docs | Same person as the Grievance Officer (row 17) | — |
| 23 | **Rights**: see a summary of your data, correct it, erase it, complain, and name someone to act for you. Answer within **90 days** at most | DPDP-A 11–14; DPDP-R 14 | ✅ docs | The policy lists them and promises 30 days | docs |
| 24 | **Data breach**: tell each affected user without delay; tell the Data Protection Board without delay, with a full report within **72 h** | DPDP-R 7 | ⚠️ | The policy promises it. Add a short "if data leaks" checklist next to the incident runbook before May 2027 | docs (later) |
| 25 | **Keep logs** of personal data processing for **at least 1 year** | DPDP-R 8(3) | 🔴 (not due until May 2027) | Google Cloud Logging keeps logs **30 days** by default. Before May 2027, set the `_Default` log bucket retention to 365 days on prod (costs a little for log storage) and change the policy's log line | code / Vortex |
| 26 | **Security safeguards** (encryption, access control, logs, backups) | DPDP-R 6 | ⚠️ | HTTPS, Firestore rules and Google's encryption at rest are in place. **App Check is not used** (grep finds none), so anyone with the API key can call Firestore within the rules. Recommended before growth, not a store blocker | code |
| 27 | **Sending data abroad** is allowed except to countries the government restricts | DPDP-A 16 | ✅ | Firestore, Storage and Cloud Run are in `asia-south1` (Mumbai). Firebase Auth and OpenFreeMap (Hungary) are outside India, which is allowed. Re-check if the AI service moves | — |

### India — animals and maps

| # | Requirement | Source | Status | What to do | Owner |
|---|---|---|---|---|---|
| 28 | **ABC Rules 2023**: community dogs are sterilised, vaccinated and returned to where they live. The Supreme Court has said relocating dogs "cannot be permitted". Recent Supreme Court orders about dogs in public institutions exist; they come from secondary sources and are not verified | ABC | ✅ docs | The terms ban posts that urge harming, poisoning, catching or relocating dogs, and point people to the municipal ABC programme. Moderators remove such comments | docs |
| 29 | **India's borders on maps.** Showing India's external boundary wrongly is an offence (Criminal Law (Amendment) Act 1990, up to 6 months, as cited by the press). The Survey of India checks maps. Apps have been pulled for it (2023; "Ablo", April 2025) | Lok Sabha reply on eparlib.nic.in + news; statute text **not verified** | ✅ / 🔎 | Snoutbook 6 hides country and state boundary layers. Before each map release, zoom out over Kashmir and Arunachal Pradesh and check no border line or disputed label shows | code (Snoutbook 6) |

### Licences

| # | Requirement | Source | Status | What to do | Owner |
|---|---|---|---|---|---|
| 30 | **OpenStreetMap (ODbL)**: show "© OpenStreetMap contributors" in a map corner, visible without a tap; it may shrink after 5 s or on pan into an (i) button. Link to `openstreetmap.org/copyright` | OSM | 🔎 | Snoutbook 6's text "© OpenStreetMap contributors · OpenFreeMap" is fine. Check the (i) opens the copyright link | code (Snoutbook 6) |
| 31 | **OpenFreeMap**: free, no key, commercial use allowed. Credit "OpenFreeMap © OpenMapTiles Data from OpenStreetMap" (the OpenFreeMap part is optional). Their privacy page: access logs without IP; error logs with IP kept 7 days; IPs up to 30 days during an attack; may use Cloudflare | OFM | ✅ docs | Disclosed in the privacy policy. Add "© OpenMapTiles" to the attribution | code (Snoutbook 6) |
| 32 | **Fonts** (SIL OFL) | — | ✅ | Done in PR #11 | — |
| 33 | **AI models in the recognition service.** Active: DINOv2 ViT-S (`timm/vit_small_patch14_dinov2.lvd142m`, Apache-2.0); breed model `timm/mobilenetv3_large_100.ra_in1k` (Apache-2.0); torchvision SSDLite and Faster R-CNN detectors (BSD-3 code, COCO-trained weights; torchvision says weights "may have their own licenses" and it's "your responsibility to determine whether you have permission") | HF Hub model cards; TV | ✅ / ⚠️ | Fine for a free app. **`BVRA/MegaDescriptor-T-224` is CC-BY-NC-4.0 (non-commercial)**. It is registered in `ai-service/app/pipeline/embedding.py` but not active: never make it the active embedder if Snoutbook ever earns money. Add a comment there saying so | code |
| 34 | **User photos.** Users must have the right to post them and give us permission to show them | IT 3(1)(b)(i), (iv) | ✅ docs | The terms grant Snoutbook a licence to show, keep and use photos to improve recognition, and say photos stay with the dog after account deletion | docs |

### The business itself

| # | Requirement | Source | Status | What to do | Owner |
|---|---|---|---|---|---|
| 35 | **Name check for "Snoutbook"** (report only) | App Store search API, Google Play search, web search, 2026-11-16 | 👤 | Nothing called Snoutbook on the App Store in India or the US (US results were unrelated reptile books), or on Google Play in India. Closest: "Snoutt" (Play), "Smart Snout" (UK nose-print lost-dog app), a US mark "SNOUTID" (serial 79444168, not opened). **IP India and USPTO searches were not done** (both need a captcha). Vortex: run a free IP India public search in classes 9 and 42 (about 15 min). Filing in India costs ₹4,500 per class for an individual or startup (fee not verified this session) | Vortex |
| 36 | **Own name or a company.** The policy names Viraaj Randhawa as the operator. Play shows his legal name, and Apple shows it as the seller. If something goes wrong, he is personally liable | — | 👤 | **Decided 2026-11-16: own name for now.** Revisit before money, ads or a big launch (a private limited company or an LLP costs money and yearly filings) | Vortex |
| 37 | **Data retention** stated and true | A-GL 5.1.1(i); DPDP-R 8 | ⚠️ | The policy lists retention per type. One promise needs code: **reports are deleted after 1 year**. Add an `expireAt` field to new reports and a Firestore TTL policy (one `gcloud` command, Vortex runs it) | code + Vortex |
| 38 | **Location data removed from photos** (ADR-0014) | security.md | ✅ | `core/images/image_pipeline.dart`. Map thumbnails are stripped too (Snoutbook 6) | — |

## What only Vortex can do

The time and cost figures are estimates.

Decided 2026-11-16: 18+ only (row 21), non-trader (row 10), own name for now (row 36), Grievance Officer Viraaj Randhawa with a new inbox (row 17). The code rows 2, 17, 21, 33 and 37 are sb5's, on `feat/legal-in-app`.

1. **Create the grievance inbox and send General the address** (row 17). One replace of `grievance.tbd@snoutbook.invalid` then fixes the docs, `site/` and the app. Turn on phone alerts for that inbox (rows 18, 19). *10 min, free.*
2. **Run the reports TTL command** from the `feat/legal-in-app` PR once it merges (row 37). *2 min, free.*
3. **Age-rating questionnaire** in App Store Connect (row 9) and Play's content rating. *20 min, free.*
4. **Declare non-trader** (row 10) in App Store Connect when submitting. *5 min.*
5. **Trademark** (row 35): IP India search; decide whether to file. *15 min to search; filing about ₹4,500 per class (fee not verified).*
6. **Own name or company** (row 36): own name for now; revisit before money or ads.
7. **Publish the policy site** (row 13): copy `site/*.html` to the `pawid-site` repo when the map ships. *5 min.*
8. **Demo account** for review (row 14). *10 min.*
9. **Report alerts** (row 1): how reports reach you within a day. *Decision; the alert is code.*
10. Later (before May 2027): 1-year log retention (row 25).
