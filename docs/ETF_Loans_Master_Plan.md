# ETF Loans — Complete Flutter Development Master Plan
**Version 1.5 | QA-05F BE-05 closure**

**9 December 2026 · UI-01.** Local UI acceptance closed for ETF-001–035. The default UI regression passed 130 tests. UI-01-QA corrected the configuration fixtures and the combined local acceptance, servicing and payments regression passed 131 tests. The standalone onboarding retry passed all seven tests. Chrome evidence covers 11 viewport sizes. Physical-device, Safari, Firefox and live provider acceptance remain pending. [Screen audit and acceptance report](UI-01-ACCEPTANCE.md)

## 1. Reference analysis and scope
Build a complete borrower-facing Flutter replica of the intern team's ETF Loans application (https://etf-loans.vercel.app/), extending the working Flutter login project rather than starting over. Sources: ETF Loans Site Map.html (mapped 14 November 2026), three batches of user-provided website screenshots, and the local login implementation/testing history. The screenshots are the latest visual reference; the site map documents earlier routing and API names. Live source and exact backend contracts remain to be inspected.

The latest references add password login, registration, recovery, a detailed landing calculator, loan disclosures and a multi-check verification flow. Notifications contain eligibility updates and timestamps; Terms and Privacy are dated 13 November 2026. Missing visual references may be designed internally using the same branding, but financial, legal and verification rules need approval.

Open inconsistencies: Terms describe OTP-only login whereas the current sign-in screen includes a password; account deletion mentions deleting history while Terms require repayment before closure; credit bureau results are simulated; selfie instructions refer to PAN while the checklist refers to Aadhaar matching. Resolve these before implementing affected features.

## 2. Current baseline
- Phase 00 baseline investigation completed.
- Existing Flutter project, theme, logo, mobile login, six-digit OTP, local Spring Boot authentication and PostgreSQL integration.
- Physical POCO F4 testing completed for the existing login scope, as reported by the user. Existing minimal authenticated HomeScreen and logout are implemented; not a complete borrower dashboard.
- Earlier issues repaired: OTP layout overflow, nullable Boolean and name parsing, duplicate submission guard and missing bearer header. Preserve regression coverage.
- Local development startup script prepared. Windows, Antigravity, 8 GB RAM, physical phone via USB; avoid emulator and redundant builds.
- Local root: `.`; projects `etf-loans-flutter`, `etf-loans-backend`. Local backend port 8080, PostgreSQL port 5432, ADB reverse TCP 8080; local development OTP only. Never expose credentials or fixed OTP in production.

## 3. Proposed screen inventory (35 screen-level views)
Some entries may become dialogs or reusable views rather than standalone routes. The earlier site map lists 24 screens in its header but 23 named screens; newer screenshots introduce additional functions. This is a proposed inventory, not a verified route count.

| ID | Module | Screen | Status |
|---|---|---|---|
| ETF-001 | Public | Welcome and landing | Implemented and accepted for internal development |
| ETF-002 | Public | Terms of Service | Implemented and accepted for internal development |
| ETF-003 | Public | Privacy Policy | Implemented and accepted for internal development |
| ETF-004 | Auth | Sign in | Internally accepted on POCO F4, including AUTH-10 |
| ETF-005 | Auth | OTP verification | Internal Android acceptance recorded in QA-04. AUTH-12 mouse focus accepted on Chrome. |
| ETF-006 | Auth | Create account | Internally accepted on POCO F4 |
| ETF-007 | Auth | Set password | Internally accepted on POCO F4 |
| ETF-008 | Auth | Forgot password | Internally accepted on POCO F4 |
| ETF-009 | Auth | Set new password | Internally accepted on POCO F4 |
| ETF-010 | Onboarding | Personal details | Implemented profile flow accepted on Chrome and Android. Full reference comparison pending. |
| ETF-011 | Onboarding | PAN verification | Synthetic verification and consent accepted on Chrome and Android. Approved PAN provider and full reference comparison pending. |
| ETF-012 | Eligibility | Checking eligibility | Implemented consent, authenticated polling and retry accepted in the local flow. |
| ETF-013 | Eligibility | Credit score and eligibility result | Implemented synthetic result and offer handoff accepted. Approved production provider and reference screenshot pending. |
| ETF-014 | Profile | Update income and details | Implemented financial persistence, consent and reassessment accepted in the local flow. |
| ETF-015 | Verification | Face verification instructions | Camera consent and positioning guidance for the synthetic flow. |
| ETF-016 | Verification | Live face check | Camera permission, preview, frame checks and randomized movement prompts. The user confirmed physical retesting of the QA-05E APK was finished. |
| ETF-017 | Verification | Face verification result | Server-persisted synthetic outcome and bounded retry. |
| ETF-018 | Verification | Loan verification checklist | Offer-scoped status with existing PAN evidence and separate synthetic and self-declared labels. |
| ETF-019 | Verification | Aadhaar verification | Versioned consent and a synthetic adapter. Hosted DigiLocker remains pending. |
| ETF-020 | Verification | Aadhaar verification result | Persisted synthetic status, masked fixture and retry. |
| ETF-021 | Verification | Address and work | Self-declared address, employer and role persist on the existing profile and reload for editing. |
| ETF-022 | Verification | Bank account verification | Validated sample inputs, consent, persisted synthetic status and masked fixture. |
| ETF-023 | Loan | Choose amount and EMI plan | Authenticated options with local synthetic pricing accepted in QA-04. |
| ETF-024 | Loan | Review and accept | Quotation review, synthetic verification and consent-gated acceptance implemented. UI-01 reviewed the summary and disclosures. |
| ETF-025 | Loan | Expanded repayment schedule | Implemented server-calculated schedule accepted in QA-04. |
| ETF-026 | Loan | Agreement and Key Facts Statement | Versioned viewer and PDF presentation implemented. UI-01 reviewed synthetic disclosures. Approved legal documents remain a separate gate. |
| ETF-027 | Loan | Loan confirmation | Synthetic application receipt implemented and rendered at 320 px with enlarged text. |
| ETF-028 | Main app | Home dashboard | BE-07 tabs, current eligibility, verification and separate reserved/outstanding principal. |
| ETF-029 | Main app | Loans and repayment management | Empty state, immutable application history and links to active loans. |
| ETF-030 | Main app | Active loan details and EMI schedule | Persisted installment dates and paise, balances and expandable principal/interest entries. |
| ETF-031 | Main app | Profile | Masked identifiers, borrower details, verification evidence, income update, legal links and sign-out. |
| ETF-032 | Main app | Notifications | Implemented inbox, read state and retry. UI-01 reviewed the compact notification card. |
| ETF-033 | Main app | Delete account | Implemented reversible request, explicit confirmation and cancellation. Compact layout reviewed. |
| ETF-034 | Payments | EMI payment initiation | Implemented synthetic EMI review and guarded submission. Dashboard handoff and retry-key behavior tested. |
| ETF-035 | Payments | Payment result | Implemented paid, failed and pending states. UI-01 rendered all three. |

External DigiLocker authentication is not a Flutter screen. Defer cross-device QR selfie handoff unless required. Help/support, sounds, preferences, all-device sign-out and PDF downloads belong to their relevant modules.

## 4. Proposed application flow
Welcome → register / sign in / reset password. Registration: mobile → OTP → set password. Sign-in: mobile + password → OTP, if approved. Recovery: mobile → purpose-bound OTP → new password. Recovery must not automatically grant unrestricted authenticated access. Preserve working OTP until replacement is approved and tested.

After authentication, complete applicable face check and inspect borrower status. New borrower → personal details/PAN → eligibility checking → result. Returning borrower → existing profile and loan status → dashboard or eligibility result. Eligible borrower → select amount and tenure → review quote, schedule, KFS and agreement → verification checklist → final acceptance → confirmation → Home/Loans/Profile. Exact order of PAN, selfie and password setup remains to be confirmed. Ineligible users must not be permitted to accept a loan. State-based navigation should be driven by backend data, not hardcoded flags.

## 5. Screen requirements and missing-screen designs
### Public pages
Welcome: green gradient hero, logo, loan highlights (up to INR 5,00,000; interest from 2% monthly; zero processing fee; same-day claim in reference), three-step process, pricing, interactive EMI calculator, eligibility criteria (reference: age 21–60, income INR 15,000 or more, score 650 or above, PAN/Aadhaar/selfie), expandable FAQ, legal footer, demo disclaimer, eligibility and sign-in actions. Treat marketing claims and criteria as reference values pending approval. Terms and Privacy: approved versioned content and back navigation.
### Authentication
Mobile +91 input, password visibility, registration/recovery links, continue to OTP, legal links. Reuse OTP boxes, resend timer, challenge verification, session storage and duplicate guards. Distinguish login, registration and recovery challenges. Testing-only demo/skip features must not bypass production authentication. Password hashing, recovery and migration of existing accounts require approved backend changes.
### Onboarding and eligibility
Collect approved identity, employment, income and existing external EMI fields with consent and PAN verification. Update screen locks name, PAN and date of birth; allows salaried/self-employed selection, take-home income and external EMI updates. Recheck eligibility without changing current loans. Checking screen supports progress and retry. Result: personalized greeting, 300–900 score gauge, credit band, date/source label, approved limit, affordable EMI and score factors (payment history, utilization, credit age, recent enquiries). Demo example: score 699 Fair, INR 1,41,000 limit, INR 16,000 affordable EMI. Never hardcode as real borrower outcomes.
### Verification
Face instructions: good light, blink/smile challenges, look straight, remove glasses/caps. Native camera preview with oval guide, permission and lifecycle handling, cancellation, retake and result; capture is not proof of liveness or identity. Approved provider must verify identity. Checklist: PAN, Aadhaar, selfie, address/work and bank; backend-driven pending/success/failure/attempt-limit states. Applicable checks show three attempts per day in reference; enforce server-side only after rules are verified. Aadhaar selection: existing or new DigiLocker account; provider-hosted authentication, secure handoff and backend-confirmed result; do not clone government login. Address/work: house/street/area, city, state, PIN, owned/rented/family/company housing, employer and optional role; save and continue. Bank screen (proposed): holder name, account number and confirmation, IFSC, why verification is required, verify action, secure provider response, masked details, retry handling. Real INR 1 verification only in authorized environment.
### Loan selection and review
Editable amount and slider bounded by approved limit; six EMI cards with affordability warnings, selected state, principal/interest bar and breakdown. Review includes principal, tenure, flat rate, interest, fees, EMI, adjusted last EMI, first due date, total repayment, expandable schedule, KFS version, net proceeds, APR, charges/cooling-off/complaints, agreement link and PDF download. Verification gate before final acceptance. Agreement/KFS viewer must use approved legal documents, preserve version and consent evidence. No invented binding terms.

Proposed expanded schedule for reference example (illustrative only): INR 50,000, six months, INR 6,000 interest, INR 56,000 repayment; five EMIs of INR 9,333 and final INR 9,335. Example dates: 24 Dec 2026 through 24 May 2027, monthly. Backend supplies actual dates, rounding and terms. Confirmation screen: success icon, amount, tenure, EMI, total and disbursement status, Go to Home. Distinguish acceptance, approval, processing and actual disbursement; never report funds sent without confirmation.
### Main application
Home: welcome name, notification bell, demo notice only for demo accounts, available limit and utilization bar, conditional Aadhaar card, new loan action, repayment schedule, credit score, help/support. Bottom navigation: Home, Loans, Profile, including inbox under Home. Loans: no-loans reference, See my limit, active/overdue/completed loans, next EMI, payment and schedule, loading/error states. Proposed active loan: outstanding repayment, paid EMI progress, next due date/amount, Pay EMI and loan detail card. Profile: name/mobile, masked PAN, DOB, employment, employer/address, income, face/Aadhaar status, sounds toggle, income recheck, legal links, sign out, all-device sign out, delete. Notifications: cards with title, body, icon, timestamp, read state. Deletion: explicit DELETE confirmation, cancellation, session revocation and approved closure/retention policy; no blind financial-record cascade.
### Payments
Proposed screens: review EMI amount → approved provider checkout → pending/success/failure result with receipt, schedule refresh and safe retry. Never collect card/UPI secrets directly. Verify provider status server-side before marking paid; prevent duplicate payments.

## 6. Shared EMI calculator
Observed reference rates: 3/6 months = 2% monthly flat; 9/12/18/24 months = 3%. Public estimate range INR 10,000–5,00,000; actual borrower offer is limited by approved available credit. Exact increments and budget rules require verification.

Illustrative formula: interest = principal × monthly flat rate × months; total = principal + interest; regular EMI = floor(total / months); final EMI = total − regular EMI × (months − 1). Example INR 50,000 for 6 months: interest INR 6,000, regular EMI INR 9,333, final EMI INR 9,335, total INR 56,000. Reference APR 40.05% for this example; do not substitute annualized flat rate for APR. Backend is authoritative for quotes, rounding, APR, fees, due dates and eligibility; use decimal arithmetic and tested rules.

## 7. Architecture and visual system
Flutter → REST JSON APIs → Spring Boot → PostgreSQL; backend also integrates approved SMS, credit bureau, identity and payment providers. Flutter handles UI, forms, state, navigation, preliminary estimates, camera and secure session storage. Spring Boot owns authorization, business rules, financial calculations, verification and transaction status. PostgreSQL persists records. Never connect Flutter directly to PostgreSQL.

Proposed feature folders (inspect before restructuring): app/routing; core/config, constants, network, errors, storage; features/welcome, authentication, onboarding, eligibility, face_verification, kyc, loan_application, dashboard, loans, payments, profile, notifications, legal; shared/widgets; theme. Reuse current code and dependencies.

Brand palette: background #F4F7F4; surface #FFFFFF; primary #0A2E1B; accent #15703B; soft accent #E2F1E7; text #0F1F16; secondary #56675C; border #D6E0D8. Headings Plus Jakarta Sans; body DM Sans; technical labels JetBrains Mono. Use original logo/assets, rounded cards, green gradient summaries, responsive spacing and accessible contrast. Shared widgets: branded header, buttons, forms, amount slider, tenure cards, detail rows, credit gauge, verification status, expandable sections, tabs, loading/error/empty states and confirmation dialogs.

## 8. Backend and database requirements
Current local auth endpoints: POST /api/auth/otp/send, POST /api/auth/otp/verify, GET /api/auth/me, POST /api/auth/logout. Other website endpoints are documented, not verified: /api/config, /api/me, /api/otp/send, /api/otp/verify, /api/otp/skip, /api/demo/login; /api/face, /api/face/submit, /api/face/handoff, /api/face/handoff/open, /api/face/handoff/status; /api/profile, /api/kyc/pan, /api/kyc/aadhaar/start, /api/kyc/aadhaar/status; /api/loan/quote, /api/loan/accept; /api/pay/start, /api/pay/confirm; /api/inbox, /api/inbox/read, /api/push/subscribe; /api/logout, /api/logout/all, /api/account/delete. Do not assume these exist in local Spring Boot.

| Domain | Backend responsibility / proposed persistence |
|---|---|
| Authentication | Existing users, OTP challenges, sessions; approved password and recovery support |
| Profile | Local bearer-authenticated create, read and finance update via `/api/borrower/profile`. Additive Flyway V3 persists profile and masked PAN evidence. |
| Eligibility | Credit assessments, consent, score, affordable EMI and limits |
| Verification | Check status, provider references, retry limits, masked bank data |
| Quotes | Amount, tenure, fees, APR, schedule, expiry |
| Loans | Accepted offers, lifecycle, remaining credit, disbursement |
| Repayment | Installments, dates, amounts and status |
| Payments | Orders, provider transaction references, reconciliation |
| Notifications | User-specific events and read state |
| Account | Preferences, session revocation and closure |
| Documents | KFS/agreement versions, acceptance evidence, receipts |

The borrower profile schema is approved for isolated local development. Remaining domains are proposals. Inspect existing schema, entities, repositories, migrations and intern backend first. No schema changes without explicit approval. Never store plaintext passwords or production secrets, log sensitive values, or expose API keys in Flutter. Use secure sessions, server authorization, data minimization, approved retention and provider validation.

## 9. Phase-wise roadmap
| Phase | Scope | Screen IDs | Deliverable |
|---|---|---|---|
| 00 | Read-only repository and architecture investigation | All | Baseline investigation completed |
| 01 | Flutter foundation, Welcome, legal screens, shared calculator and navigation | 001–003 | Implemented and accepted for internal development |
| 02 | Authentication | 004–009, AUTH-10 | Internally accepted on POCO F4 |
| 03 | Borrower onboarding, PAN, consent and profile | 010–011, 014 | Local Chrome and QA-04 Android acceptance complete. Approved live PAN provider pending. |
| 04 | Eligibility | 012–014 | Local assessment and reassessment accepted on Chrome and Android. Production provider pending. The later QA-05 CI Flutter regression passed. |
| 05 | Loan selection, review, KFS and agreement | 023–026 | Authenticated synthetic quotations for ETF-023–025 accepted in QA-04. Approved ETF-026 disclosures and final acceptance remain gated. |
| 06A | Face verification and checklist | 015–018 | Native capture and offer-scoped synthetic checklist integrated in BE-05. Physical retesting finished per user. Production face verification pending. |
| 06B | Aadhaar, address and bank verification | 019–022 | Synthetic Aadhaar and bank checks and self-declared address/work persistence integrated in BE-05. Live provider integrations pending. |
| 07 | Acceptance and lifecycle | 027 | Authorized sandbox loan workflow |
| 08 | Borrower dashboard, Loans, Profile | 028–031 | Complete authenticated navigation |
| 09 | Payments, notifications, account management | 032–035 | Borrower self-service |
| 10 | Final integration and testing | All | Verified end-to-end physical-device application |

Use a separate focused coding-agent task per phase. No implementation before Phase 00 findings and approval. External dependencies may require clearly labeled sandbox fixtures; never present simulations as real credit, verification or payments.

## 10. Testing and acceptance

Phase 01 verification for this checkpoint recorded zero Flutter static analysis issues, 38 of 38 Flutter regression tests passed, and a successful Android APK build. Legal content authorization and final physical-device acceptance remain pending.

Every phase: visual comparison with references; responsive layout with keyboard and narrow widths; forward/back and conditional routing; contract tests using actual backend DTOs including null/missing fields; persistence and ownership checks; useful network/validation/session errors; automated test results and manual physical-device validation. Financial tests: decimal rounding, eligibility restrictions, expired quotes, incomplete checks, duplicate acceptance, retry and duplicate payment protection, provider reconciliation. Security tests: missing/invalid/expired/revoked sessions, unauthorized cross-user access, no secret leakage, local mock isolation. Do not mark completed without evidence; distinguish source inspection, agent-reported tests and actual manual tests.

## 11. Coding-agent workflow and skills
Discover actual installed skills before invoking them. Relevant expertise: Flutter/Dart, responsive UI, navigation/state, Java/Spring Boot/Security, REST contract testing, PostgreSQL/JPA/Flyway, decimal financial calculations, camera lifecycle, approved KYC integrations, payment checkout/webhooks/idempotency, widget/integration testing and debugging. Use only skills relevant to each task. Inspect before editing; reuse existing code; avoid duplicate functionality, unrelated changes, destructive Git/database operations, unapproved migrations and commits/pushes. Report changed files, actual commands/test outcomes, blockers and assumptions. Prefer module-by-module implementation over all-UI-first or all-backend-first. Preserve the tested authentication baseline and test each module on POCO F4.

## 12. Decisions pending approval
Continue existing Flutter project and PostgreSQL. Preserve OTP baseline. Decide whether to reuse the intern backend or extend local Spring Boot (separate backend only with team authorization), whether password authentication is required, and whether provider integrations are sandbox-only initially. Match screenshot designs; design missing views internally. Native camera for mobile, defer QR handoff unless required. Defer cloud deployment for now. Admin/financier portals outside borrower scope. Confirm approved legal documents, credit/business rules, consent, retention, provider credentials and actual integration contracts before implementing affected features.

## 13. Phase 02 internal acceptance
ETF-004–009 and AUTH-10 passed physical-device acceptance on the POCO F4. Planned authentication journeys were accepted for internal use.

- Automated PostgreSQL V1-to-V2 verification remains open after connection resets. The independent seeded SQL check verified record preservation.
- Both focused AUTH-10 Flutter tests passed. The broader rerun passed 42 tests and left five incomplete after a runner interruption.
- Deployment requires real SMS, provider timing checks for account enumeration, HTTPS, shared throttling before scaling, and intern backend contract verification. Keep older backends away from the V2 authentication database and isolate local mock credentials and data.

## 14. Phase 03 and Phase 04 implementation status

BE-01, BE-02, BE-01A and BE-01B are complete for isolated local Chrome development. The user reported all nine final manual Chrome checks passed, including profile persistence, finance updates, employment selection, logout and AUTH-12 OTP mouse focus. BOR-01 corrected the selected employment display. Testing confirmed BOR-02 returns `422` for a nonfixture PAN and accepts the supported synthetic fixture.

- Flyway recorded the existing isolated `etf_loans_device` schema at V2 and applied V3. Snapshots of all four authentication tables matched before and after provisioning. Local startup keeps Flyway disabled and Hibernate schema validation enabled. The Chrome launcher and synthetic fixture are documented in [Windows local development](LOCAL-DEVELOPMENT-WINDOWS.md).
- Six profile API tests passed on isolated PostgreSQL, and the focused V2-to-V3 preservation test passed. The H2 run recorded 53 passed and seven skipped. Live smoke tests verified synthetic PAN acceptance, profile creation and retrieval, financial updates, duplicate handling, ownership isolation and rejection of identity changes. The synthetic PAN provider is opt-in for isolated local/test profiles. An approved live PAN provider is pending.
- ETF-012 presents progress, unavailable and retryable failure states. Authenticated Home starts an initial check only after confirmed PAN verification and profile persistence. A recheck starts only after ETF-014 confirms a save. An expired session takes the borrower to sign-in.
- ETF-013 presents the service’s decision and any supplied score, credit band, date, source, factors, approved limit and affordable monthly EMI. ETF-014 is accessible from the result. The Phase 05 handoff opens loan selection only for an eligible result with a server-issued offer reference.
- BE-03 connects the eligibility and offer states to the authenticated backend. The result displays a synthetic label when using a local fixture.
- Targeted Dart analysis found zero errors or warnings for the onboarding adapter and corrections. At the Chrome checkpoint, the widget harness stalled during Flutter bootstrap and the desktop runner exited during native asset setup. The run left the AUTH-12 regression, seven onboarding tests and six eligibility tests incomplete. QA-04 subsequently recorded manual Android acceptance.

## 15. Phase 05 implementation status

- ETF-023 through ETF-026 implement authorized amount and term selection, quote review, an expanded installment schedule, and versioned agreement and Key Facts Statement views. Selection stays in memory when returning from review. The public EMI calculator remains illustrative.
- BE-04 subsequently integrated local loan options, quotes and schedules. Acknowledgment is local to the reviewed quote. Approved document contracts, verification and final acceptance integration remain pending.
- The site map and existing brand references informed the initial UI. Screen-specific screenshots were unavailable for comparison. Targeted Dart analysis passed with zero issues. See BE-04A and QA-04 for later rendered and device acceptance.

## 16. Phase 06A implementation status

- Authenticated loan quote review links to the offer-scoped checklist. Face preview opens after explicit consent. The camera session boundary provides a preview texture and provider result without passing biometric payloads to Flutter. Returning to the checklist refreshes status from the service.
- The configured service reports unavailable. Camera and approved KYC adapters and backend checklist integration remain pending. Final acceptance remains disabled. Screen-specific screenshots were unavailable for rendered comparison.
- Targeted Dart analysis passed before the final provider-action gating change. The cached analyzer crashed on the final checks. Three new widget tests and the updated quote-review navigation test await Flutter execution.

## 17. Phase 06B implementation status

- ETF-019 and ETF-020 implement Aadhaar consent, hosted handoff states, and provider-driven results. The interface accepts only the final four digits for display after provider-confirmed completion.
- ETF-021 keeps an offer-scoped address and employment draft in memory until submission or checklist exit. ETF-022 validates account confirmation and IFSC. Bank inputs are disabled until an account verification service is configured. The checklist reloads authoritative status when borrowers return from a check.
- DigiLocker, address and bank submission adapters and offer-scoped checklist data remain integration blockers. The reference routes were inaccessible and screen-specific screenshots were unavailable locally. Targeted Dart analysis passed with zero issues. Four focused widget tests await execution.

## 18. QA-01 borrower preview

- `etf-loans-flutter/tool/borrower_preview.dart` is a debug-only entry point for ETF-010 through ETF-026. It injects synthetic scenarios and does not connect to the backend. Manual Chrome acceptance used the normal application with the isolated backend.

## 19. BE-03 eligibility backend and Flutter integration

- V4 adds `financial_revision` and `eligibility_assessments`. Financial changes advance the revision. Assessment and offer lookups reject expired records, stale revisions and foreign owners. Reused assessments retain each submission’s key and consent independently.
- Bearer-authenticated POST and GET at `/api/borrower/eligibility/assessments` and `/api/borrower/eligibility/assessments/{id}` return 202 with Location, 200 for a current result, 404 for missing or foreign assessments, 410 for stale or expired assessments, 409 for prerequisite or key conflicts, and 503 for provider unavailability.
- A profile lock guards reservation and publication. Provider work runs outside database transactions with a five-second timeout, a twenty-second reservation deadline and a 24-hour result lifetime. These are operational defaults. The explicitly enabled eligible, ineligible and failure fixtures run against isolated local or test data. An approved production credit provider is pending.
- Isolated PostgreSQL passed 68 tests, including V1–V4 preservation, ownership, consent, concurrency, expiry and offers. H2 passed 60 tests with eight PostgreSQL-only skips. Flyway applied V4 to `etf_loans_device` and preserved the existing profile and authentication rows. The runtime grant allows SELECT, INSERT and updates to mutable lifecycle and result columns.
- Live HTTP checks passed on `etf_loans_device` for health, the eligible, ineligible and failure fixtures, and the disabled provider. The eligible check covered replay, foreign ownership and expiry after a financial change.
- ETF-012/013 and ETF-014 use the real eligibility APIs. ETF-023 opens after a server revalidation of the offer. BE-04 added quote integration. See [Windows local development](LOCAL-DEVELOPMENT-WINDOWS.md#eligibility-in-chrome) for manual acceptance.
- Targeted Dart analysis completed with zero errors and warnings and six SDK deprecation notices. Three adapter scenarios passed on the Dart VM. The Dart client also verified consent, polling, offer validation and a financial recheck against the running device backend. The Flutter desktop runner failed in a native-asset hook, and the Chrome test iframe stalled during startup. Widget execution and rendered comparison with the screen references remain pending.

### BE-03B reassessment and stale offers

- PostgreSQL showed that the fixed synthetic provider returned identical amounts on distinct financial revisions and offer references. The optional `financial-fixture` uses exact income and EMI test tuples and stays behind the existing isolated provider guard.
- The original Chrome build returned HTTP 410 when selecting a stale offer from the result screen. An already-open ETF-023 stayed visible on tab return without another server check. The corrected build requests a fresh response before opening ETF-023 and when an open selection returns to the foreground. A stale result clears the offer and requires fresh consent, a new idempotency key and a recheck.
- Nine focused backend tests passed. Live Dart and PostgreSQL checks verified revisions 0, 1 and 2, distinct assessment and offer IDs, distinct amounts, and HTTP 410 for both superseded assessments. [Two-tab Chrome retest](LOCAL-DEVELOPMENT-WINDOWS.md#eligibility-in-chrome)
- Two actual Chrome tabs passed against `etf_loans_device`. Clicking a stale result hit a live GET 410 and kept ETF-023 closed. Resuming an already-open ETF-023 after an EMI update also hit a live GET 410, closed the screen and requested fresh consent. A current offer opened ETF-023 after a GET 200. The database showed assessment and offer prefixes `e657f249/e425ab43` (revision 0), `6c0759ed/52b7eb66` (revision 1) and `98b426e5/ceb6b4c2` (revision 2).

### BE-03C and QA-02/03 acceptance

- The reported QA-03 manual run recorded 18 passes across authentication, onboarding and the four original financial fixtures. Subsequent attempts with ₹48,000 income and ₹6,000 EMI failed within 31–71 ms because the synthetic provider used an exact-pair lookup. This was separate from the earlier reported 15 pass, 22 fail and one pending run.
- BE-03C replaced the lookup with a development-only paise calculation that preserves the four fixture results. The focused backend run passed 16 tests. Nine live device PostgreSQL cases passed, including ₹60,000 income and ₹10,000 EMI, decimal and boundary inputs, and repeat requests. Normal Chrome verified stale-offer HTTP 410 on click and tab resume. V4 remained unchanged.
- QA-02 verified persisted launcher defaults, authenticated API smoke, the normal Chrome app on port 7357 and all 18 debug-preview entries. QA-03 verified normal Chrome with fresh and existing synthetic borrowers, fixed sign-in route session restoration and the DOB year, and added bounded startup retry for PostgreSQL recovery. Three launcher regressions passed. The Flutter widget runner was blocked by Windows access to Android Studio's Java executable.

## 20. BE-04 loan quotations

- Approved V5 adds only `loan_quotations` in the borrower-local Flyway location. It ties each quote to its current V4 assessment and borrower financial revision and stores an immutable pricing snapshot, the pricing version, an expiry and a borrower-scoped idempotency key.
- The authenticated contract uses `GET /api/borrower/loans/offers/{offer}/options`, `POST /api/borrower/loans/offers/{offer}/quotes` and `GET /api/borrower/loans/quotes/{id}`. POST requires an `Idempotency-Key` and takes only integer `amountPaise` and `months`. An expired or stale offer or quote returns HTTP 410. Cross-borrower IDs return HTTP 404. The same key and request replay the same current quote. A changed request using that key returns HTTP 409.
- The opt-in `synthetic-flat-v1` pricing uses ₹10,000 steps through the lower of ₹500,000 and the approved limit, including an off-grid cap. Monthly flat interest is 2% for 3 or 6 months and 3% for 9, 12, 18 or 24 months. Fees are zero. Interest rounds half up to paise, regular EMI rounds down to whole rupees, and the final EMI closes the balance. Affordability uses the larger installment. Due dates follow the issue date in Asia/Kolkata. Quotes expire at the earlier of 15 minutes or offer expiry.
- Normal Flutter routes consume server options, quote terms and schedule. Reopening the selection preserves the chosen amount and tenure while returning from review. Quote review and schedule revalidate on resume. Approved APR, disclosures and final acceptance remain gated. Production pricing returns HTTP 503 without an approved implementation.
- Fifteen focused PostgreSQL tests and five focused Flutter quotation tests passed. Focused Dart analysis reported no errors or warnings and five Flutter Material deprecation notices. Two eligibility widget failures in the wider run reproduced on unmodified HEAD. On `etf_loans_device`, Flyway applied V5 only, validated history and verified preservation of existing authentication, borrower and eligibility records. The existing runtime role was granted quote-table SELECT and INSERT.
- Normal Chrome against `etf_loans_device` verified authenticated ETF-023 options, the ETF-024 ₹10,000 six-month quote, and the ETF-025 persisted schedule. After an income update in a second tab, resuming the open schedule returned HTTP 410 and showed the stale notice. Final acceptance was gated in review.

See [BE-04 local verification](LOCAL-DEVELOPMENT-WINDOWS.md#loan-quotations-in-chrome).

### BE-04A visual verification

- The running debug server on port 7357 returned empty HTTP 404 responses for the Flutter asset manifests, logo and font. A fresh web release contained the generated manifests and original assets. The documented loopback workflow now serves the validated release bundle on port 7360 with caching disabled for local verification.
- ETF-023 uses the existing brand tokens for the amount, slider and responsive tenure grid. ETF-024 and ETF-025 use matching dividers. Quotation calculations, requests, navigation and stale handling were preserved.
- Normal Chrome captured the public, sign-in, onboarding, PAN, eligibility, loan selection, review, schedule and verification screens. The corrected three-column tenure grid was inspected at 390 px. Both manifests, the logo, SVG, all three custom fonts and Material Icons returned nonempty HTTP 200 responses.
- ETF-018 has an offer-scoped checklist interface and unavailable-provider states. An approved backend adapter remains pending. ETF-026 has a versioned viewer and verified unavailable state. Approved agreement and KFS content and download integration remain pending. Final acceptance stayed gated.
- The BE-04A Windows build reached `:app:compileFlutterBuildDebug`, where Windows denied a Flutter child-process launch. QA-04C later produced the APK in GitHub Actions.
- Finalization added a fail-closed proxy check for local synthetic mode. The recorded Chrome acceptance predates this guard. No application rebuild was run during finalization.
- An approved production pricing provider remains pending.

## 21. QA-04 physical Android acceptance

QA-04 is closed. BE-01 through BE-04A are accepted for the implemented local scope, covering borrower onboarding and profile persistence, synthetic PAN and eligibility, offer handoff, loan options, quotation review and schedule, and BE-04A visual updates. The user reported successful installation and **15 of 15** manual acceptance checks on POCO F4 serial `<device-serial>`.

GitHub Actions run `45992861254` built the fresh ARM64 debug APK from commit `f3a7eba`. The APK signature, ARM64 libraries and debug loopback configuration were verified. The downloaded APK's SHA-256 matched the device copy at `/sdcard/Download/ETF-Loans-BE04.apk`. ADB reverse mapped device port `8080` to the local backend. [Actions run](https://github.com/mohan2901-05/ETF---login/actions/runs/45992861254) · [APK artifact](https://github.com/mohan2901-05/ETF---login/actions/runs/45992861254/artifacts/15194567486)

Use the Ubuntu GitHub Actions workflow for new APKs. Windows attempts encountered Flutter launcher and JNI/CMake/Ninja process failures. CI and local debug keystores can sign the same app ID with different certificates and block in-place updates. [Build and device setup](LOCAL-DEVELOPMENT-WINDOWS.md#android-apk-build-and-device-setup)

Pending work

- Establish consistent development signing for CI and local APK upgrades.
- Resolve the two pre-existing eligibility widget failures reproduced on the earlier unmodified baseline.
- Integrate approved production PAN and eligibility providers, camera and face verification, the offer-scoped KYC checklist, Aadhaar/DigiLocker, address/work submission and bank verification.
- Integrate approved pricing and APR, versioned KFS and agreement content and downloads, and final loan acceptance with backend verification and consent evidence.

## 22. Working references
- ETF Loans website: https://etf-loans.vercel.app/
- ETF Loans Site Map.html (14 November 2026)
- User-provided screenshot batches: IMG_2681 through IMG_2724 (including welcome, sign-in, result, offer, review, checklist, Home, Loans, Profile, account/recovery, update, Aadhaar, face, address/work, deletion, notifications and legal pages).
- Existing local project and login repair/test reports. Exact current repository and backend access remain to be confirmed in Phase 00.

## 23. BE-05 borrower verification and dashboard

**Approved decisions, 2 December 2026.** V6 is additive and belongs to the existing synthetic-only Flyway location. It adds nullable address/work fields to the borrower profile and one attempt table keyed to the owner and eligibility assessment. V1–V5 need no changes or backfill. PAN status comes from the existing profile. Verification advances no loan approval or final acceptance.

Local/test-only synthetic adapters require current consent and an owned, unexpired offer. Attempt IDs are single-use and results are replay-safe. An attempt expires within five minutes. A borrower can start up to three attempts per check in a rolling 30-minute window. Face, Aadhaar and bank results apply to the offer. Address/work fields are self-declared and belong to the profile. Only the approved bank fixture code reaches the server. The adapter returns a fixed mask. The Aadhaar flow has no number entry and no DigiLocker redirect in this phase.

On Android, camera frames are sampled in memory for exposure and face position. The borrower centers their face, follows a randomized up/down prompt, and recenters before capture. Browsers use platform face detection when available and offer clearly labeled guided steps otherwise. Frames stay on the device and are discarded. The provider records a synthetic outcome. Production identity matching, certified liveness and hosted DigiLocker remain future integrations. Production verification fails closed.

### BE-05 verification instructions

1. Run `verify-phase02-backend.ps1` with the installed Maven path against its temporary PostgreSQL suite. Set `MAVEN_OPTS` to `-Daether.syncContext.named.factory=noop` if Maven cannot open its cache lock. The suite covers V1–V6 preservation, borrower ownership, expiration, replay, retries and the unchanged quote flow.
2. Use the isolated V6 cluster and scoped runtime defined by the [QA-05A Windows guide](LOCAL-DEVELOPMENT-WINDOWS.md#qa-05a-isolated-be-05-acceptance). Start the acceptance services with `qa05a.ps1 -Action Start -VerificationScenario pass`.
3. Run `flutter analyze` and `flutter test --no-pub --concurrency=1 --reporter expanded`. Open the QA-05A Chrome bundle at `http://127.0.0.1:7365`. Confirm new borrower onboarding, current eligibility, dashboard progress, all checklist steps, refresh and return to loan review. The bank fixture is displayed in the form.
4. Run the existing **QA-04C ARM64 debug APK** workflow on the approved BE-05 revision. Install the `ETF-Loans-BE05-arm64-debug` artifact on the POCO F4 and use `adb reverse tcp:8080 tcp:8085` to reach QA-05A. Check camera permission denial and recovery, positioning, weak light, movement retry, app backgrounding, capture and persistence. Check Chrome with the same account for consistent checklist state.

### BE-05 implementation evidence

- The H2 regression ran 79 tests with 66 passes and 13 PostgreSQL-only skips. In a disposable PostgreSQL 18.7 cluster, the V5-to-V6 preservation test and all 11 eligibility, quotation and verification integration tests passed. A Windows PostgreSQL child exited with `0xC0000005` during later suites and reset their connections.
- The Flutter VM regression passed 84 tests. The quotation API file failed to start in that run and both of its tests passed on retry. The focused retry passed 13 tests, including dashboard navigation, camera cancellation and movement, and the existing verification screens.
- The normal Flutter web entry point compiled into `.dart_tool/be05-app`. A Chrome preview rendered the dashboard at 1473 and 390 CSS pixels. The desktop comparison checked the reference header, green borrowing-limit card and two-column composition. The narrow capture confirmed the cards stack and remain within the viewport. The preview used synthetic fixtures. The automated Chrome suite stalled during the installed Flutter SDK's test iframe bootstrap.
- QA-05A passed the 45 previously interrupted PostgreSQL cases across targeted reruns and all 28 HTTP checks. The user reported that manual BE-05 Chrome functionality passed.
- QA-05E built commit `40a4d2d` in GitHub Actions. The signed APK matched its SHA-256 after transfer to POCO F4 `<device-serial>`. The 13 focused Flutter tests and 28 HTTP checks passed. [Actions run](https://github.com/mohan2901-05/ETF---login/actions/runs/46822445548) · [APK artifact](https://github.com/mohan2901-05/ETF---login/actions/runs/46822445548/artifacts/15576133013)

### QA-05F closure

BE-05 is closed for the local synthetic scope. On 2 December 2026 the user confirmed that physical retesting of APK commit `40a4d2d` was finished. The user supplied no per-check results or revised pass total. No outstanding acceptance blocker was reported at closure. Keep the V5 demo and isolated V6 acceptance environments on their existing databases and ports.

Pending technical debt includes approved production OTP delivery, PAN and credit eligibility, face identity verification and any approved liveness capability, hosted DigiLocker, bank account verification, and production pricing/APR. Address/work data remains self-declared. The QA-05E APK certificate differed from the installed build. Consistent upgrades require an approved QA signing key managed outside Git.

Start BE-06 by agreeing on server-side final acceptance gates for a current owned quote, authoritative verification evidence, approved versioned KFS and agreement, and recorded consent. Confirm any required schema changes before implementation.

### DES-01/02 and BE-06 approval gate

**Verified score trace.** Both eligible scenarios call `SyntheticEligibilityProvider.approved`, which constructs score 699. Ineligible and failure paths supply no score. `EligibilityService` writes the provider metadata to `eligibility_assessments.score_metadata` and reconstructs API `creditScore` from it. Flutter's `ApiEligibilityService` reads the API fields and the result and dashboard render the supplied score. Financial rechecks can vary the approved limit and affordable EMI while the fixture score repeats.

**Proposed score policy.** Use a local/test setting independent of pricing and affordability with fixture values `legacy-699` (default), `alternate-742`, and `unavailable`, a versioned synthetic source and no inferred credit band. Persist the result per assessment and retain it through refresh and relogin. Suppress expired/superseded scores in the current dashboard. Verify that the two scores and the missing-score fixture produce identical eligibility limits for identical finances. Score policy remains proposed.

**Proposed V7.** Add `classpath:db/loan-acceptance-local` as an explicit Flyway location on a disposable V7 database. Add a unique key on `loan_quotations(profile_id, id)` for owner-qualified foreign keys. Keep V1–V6 migration files and existing data intact. No backfill.

- `loan_quote_documents` has `quote_id UUID` as primary key and FK to the quote, `policy_version VARCHAR(64)`, `created_at TIMESTAMPTZ`, plus `kfs_pdf`, `kfs_sha256`, `agreement_pdf`, `agreement_sha256` as `BYTEA`. All fields required, with bounded populated PDFs and 32-byte digests. One write-once pair per quote.
- `loan_applications` has `id UUID` as primary key, `profile_id UUID`, unique `quote_id UUID`, `idempotency_key VARCHAR(128)`, `request_sha256 BYTEA`, `consent_version VARCHAR(64)`, `submitted_at TIMESTAMPTZ`, and `status VARCHAR(16)` constrained to `submitted`. All fields required. Unique owner/key pair, 32-byte fingerprint, FK to `loan_quotations(profile_id, id)` and FK to the document pair via `quote_id`. Submission time records consent acceptance.

**Proposed submission.** Authenticate every read and write. In one borrower-lock transaction, enforce synthetic mode, current owned quote and offer, expiry, financial revision, existing PAN and offer-scoped synthetic face/Aadhaar/bank checks, and saved self-declared address/work. Recompute both PDF digests and match the explicit consent request to both hashes and the current policy version. An exact owner/key replay returns the existing confirmation even after quote expiry. Conflicting payloads or a competing key for that quote produce no second application. Serve accepted terms and documents to the owner after expiry using private no-store responses. Fail closed in production and mixed profiles.

**Proposed document and APR policy.** Use quote creation date in Asia/Kolkata as the assumed proceeds date. Solve the annual rate that equates net proceeds with the sum of installment cash flows discounted by `days / 365`, using authoritative paise amounts and persisted due dates. Round the percentage half-up to two decimals for display. Reject invalid inputs or nonconvergence. Both PDFs show versions, amounts, rates, fees, APR basis and schedule with a synthetic label on every page. State that submitting creates no binding loan or fund movement. Mark cooling-off, collection, complaints, prepayment and late-charge policies inapplicable to this simulation.

**Proposed dependency.** Add only Maven `org.apache.pdfbox:pdfbox:3.0.8` and embed an existing licensed font after verifying the rupee glyph. Fetch PDF bytes with owner authentication and use browser Blob URLs and Android document APIs. No Flutter package, ABI, or Gradle change is proposed. [Apache PDFBox documentation](https://pdfbox.apache.org/3.0/getting-started.html)

**Proposed acceptance.** Separate PostgreSQL cluster/database, local backend 8087 and Chrome 7367, subject to port availability. Run fresh V7 and upgrade from synthetic V6 fixtures. Use a verified owner with an eligible ₹50,000 six-month quote at 2% flat per month, ₹6,000 interest, five ₹9,333 installments and a ₹9,335 final installment. Freeze the issue date at 2 December 2026 for an independent effective APR vector of 48.43% under the proposed convention. Cover owner isolation, missing verification, expiry/revision, tampered hashes, replay/conflicts, concurrency, rollback and historical ETF-027 confirmation after relogin. Keep BE-07 out of scope.

**Preapproval evidence.** The focused H2 suite passed 6 tests and skipped 6 PostgreSQL-only tests. Temporary PostgreSQL cluster startup failed in Windows, including during post-bootstrap initialization on the direct executable attempt. The focused Flutter run passed 27 tests and one test file failed during engine loading. A later run rendered both mobile and desktop fixtures after the visual fixes. Flutter launcher and child process errors blocked the full regression and the focused retry. These results do not close BE-06.

### BE-06 implementation after policy approval

The approved synthetic score fixtures, non-binding PDF policy, Actual/365 APR and PDFBox 3.0.8 are implemented. PDF and submission routes are opt-in and require the dedicated loopback V7 database and scoped runtime role. Loan terms come from the stored quote. Both PDFs and SHA-256 hashes are persisted, and authenticated downloads return the original bytes. Submission rechecks ownership, quote and offer currentness, financial revision and all required verification while holding the borrower lock. Exact replay returns the same reference. A competing key or different consent cannot insert another record for the quote. ETF-027 and the Home application action display the persisted reference. Submission creates synthetic submitted status only.

The [isolated startup and Chrome acceptance guide](BE-06-ACCEPTANCE.md) contains the approved V7 SQL and grants, the runtime and provisioning commands, the ₹50,000 fixture, and the integrated HTTP checks.

**Verification.** Ten focused JVM tests passed, covering the two APR vectors, both generated PDF contents, versioned score fixtures, consent mismatch, unverified and expired submissions, replay and foreign access. Both PDFs were rendered and reviewed visually. Fifteen focused Flutter regression tests passed and the new ETF-027 consent widget test passed separately. The attempted V1–V6 PostgreSQL rerun started a disposable server, then Windows terminated a database backend during fixture setup with `0xC0000005`. The temporary PostgreSQL servers were stopped. The Flutter JavaScript web target failed during compilation. A second attempt reached the SDK updater and was stopped. The web bundle, V7 migration, concurrent PostgreSQL replay and live Chrome flow remain unverified.

### QA-06A isolated V7 verification

Owner provisioning applied the approved V7 SQL to `etf_be06` on PostgreSQL 18.7, loopback port 55437. Flyway validated history 1–7. Seeded user, borrower profile, assessment, quote and verification data, along with V1–V6 history, matched before and after V7. Effective V7 grants were SELECT/INSERT without UPDATE, DELETE or TRUNCATE. The normal Flutter web build compiled with the existing direct Dart fallback and `--no-tree-shake-icons` to `.dart_tool/be06-web`. The separate backend package passed 15 JVM tests, including the auth guard regression for the exact V7 URL, role and local opt-in.

`qa06a.ps1 -Action Verify` passed 61 HTTP checks against the PostgreSQL-backed app on the Chrome origin. The run verified both PDF hashes against the original bytes, Actual/365 APR rounding, verification prerequisites, mismatched consent rejection, simultaneous duplicate requests, competing keys, cross-account rejection, expiry, financial revision, and the persisted reference after logout and relogin. The expiry check used the owner-only disposable quote fixture. Headless Chrome mounted the normal Flutter app at `http://127.0.0.1:7367`. The idle QA-05A database was stopped using its existing launcher. QA-06A remains available for manual browser walkthrough. Use `qa06a.ps1 -Action Stop` when finished.

### QA-06B Chrome acceptance

The user confirmed that BE-06 passed Chrome acceptance and that the team demo succeeded on 2 December 2026. QA-06A recorded 15 passing JVM tests and 61 passing PostgreSQL-backed HTTP checks. Flyway validated V1–V7, preserved the seeded V1–V6 data, and verified SELECT/INSERT-only runtime access to the new tables. Combined Android acceptance remains pending.

### BE-07 synthetic servicing and QA-07A

The user approved [corrected V8 SQL, scoped grants and synthetic lifecycle](BE-07-V8-PROPOSAL.md). Only one submitted or active exposure can reserve a borrower at a time. Activation copies accepted installment terms in exact paise and retains historical ownership independently of a reservation. The operator refuses late activation without altering dates and can explicitly cancel pending submissions with permanent audit evidence and atomic reservation release. Borrower APIs expose only owner-scoped servicing reads. V1–V7 and the accepted document format are preserved.

ETF-028–031 use the existing Flutter theme, Home–Loans–Profile shell, authenticated eligibility and profile data, application history and persistent installment detail. The balance uses the current offer and counts reserved or outstanding principal once. ETF-030 uses the accepted ETF-024/025 review layout as its visual basis. Payments and notifications remain in BE-08.

The [QA-07A acceptance guide](BE-07-ACCEPTANCE.md) lists preparation and startup commands, ports, fixtures and manual visual checks. The focused isolated backend package passed 16 JVM tests and QA-07A passed 72 HTTP checks through the Chrome origin. On PostgreSQL 18.7, Flyway validated V1–V8, preserved V7 rows and document hashes, backfilled the outstanding legacy reservation, and verified scoped grants. A separate duplicate-owner test confirmed transaction rollback on V8. The smoke covered competing submissions, concurrent activation replay, late refusal and cancellation replay, owner isolation, exact persisted schedules and balance transfer. Flyway issued a compatibility advisory for PostgreSQL 18.7 and completed validation.

The Flutter regression run passed 83 tests with one widget failure and three suite-load interruptions on Windows. The retry callback was corrected. A focused rerun passed all 19 tests across the dashboard and the three interrupted files. The 320px widget test used 1.5× text. The analyzer reported 56 diagnostics, including the installed Flutter SDK's Material deprecations. Keep manual Chrome walkthrough acceptance separate from automated results.

The compiled Chrome app rendered ETF-028, ETF-029 and ETF-031 at 390px and the desktop Home at 1440px. The comparison checked the gradient credit card, empty-state action, key-value profile and location of the three tabs. The visual pass strengthened the account headings and removed link styling from the navigation labels. All four dashboard widget tests passed after that adjustment. Windows terminated the stock ink shader compiler after app compilation. Restoring the existing shader from the matching BE-06 Flutter engine restored the QA-07A bundle, and Chrome rendered the updated screens. The integrated active-loan interaction and complete manual Chrome walkthrough remain acceptance steps.

### QA-07C account continuity

The analyzer baseline comparison reproduced 56 diagnostics with zero errors, one pre-existing warning, 54 pre-existing infos and one BE-07 info for the Material import in `borrower_account_tabs.dart`. The pre-existing warning is in `loan_review_screen.dart`. No BE-07 error or warning required a source fix.

The user reported that newly tested BE-07 functionality worked and earlier credentials failed. QA-07C identified independent V5–V8 databases and confirmed that QA-07A retained all 10 V8 accounts across restart. The user approved a protected V8 clone as the baseline for separately approved V9+ migrations. The [account continuity guide](QA-07C-ACCOUNT-CONTINUITY.md) covers the dedicated persistent target, fresh authentication and recovery policy. Earlier accounts and the V7/V8 identity conflict remain in their original environments. The user report did not specify full manual BE-07 Chrome walkthrough coverage.

QA-07C database closure is verified. The protected backup restored to `etf_borrower_dev` on loopback port `55439`. All 12 durable tables matched the source across the 10 accounts, nine password hashes, borrower and servicing records, V1–V8 history and immutable documents. The clone has empty session, OTP challenge and password grant tables. The current BE-07 launcher keeps using QA-07A. Apply V9 only after approval and after explicit BE-08 target setup.

BE-08 implements ETF-032–035 with synthetic EMI review and receipts, owner-scoped inbox and deletion requests, and installment balances derived from successful settlement. The protected V8 backup, disposable V9 restore and promoted V9 on `etf_borrower_dev:55439` matched all preexisting rows, V1–V8 history and document hashes. Function ownership and scoped role grants passed on both V9 targets. The rehearsal passed 131 HTTP checks, including pending resolution, final EMI, fresh login and competing transactions. The production-mode JavaScript web bundle built successfully. See the [approved design](BE-08-V9-PROPOSAL.md) and [Windows runbook](LOCAL-DEVELOPMENT-WINDOWS.md#be-08-borrower-payments).

### QA-08D manual acceptance

**BE-08 is functionally closed for ETF-032–035.** On 4 December 2026, the user confirmed Chrome acceptance at **12/12** and physical Android acceptance at **24/24** on the POCO F4 using the QA APK built from commit `e1ed39f`.

| Physical Android acceptance area | Passed |
| --- | ---: |
| Authentication | 3/3 |
| Loan acceptance | 7/7 |
| Servicing | 4/4 |
| Payments and accounts | 10/10 |
| Total | 24/24 |

Production integrations remain pending, including live loan servicing and payment provider integration. The accepted flows used the local synthetic environment. See the [Windows runbook](LOCAL-DEVELOPMENT-WINDOWS.md#be-08-borrower-payments) for startup and operator commands and [QA Android signing](LOCAL-DEVELOPMENT-WINDOWS.md#qa-android-signing) for the device setup.

**BE-09 technical debt.** Investigate the remaining Windows PostgreSQL native instability, including access violations and subprocess creation failures, and verify the five skipped backend tests. The faulting native module remains unverified.

### BE-09A backend security and database readiness

- `GET /api/health` validates a pooled database connection and returns HTTP 503 during database unavailability. Database connection failures during bearer validation or request handling return a generic, non-cacheable 503. The BE-08 launcher checks HTTP readiness through Java and the proxy and retains the first native startup attempt's logs. The authenticated 55439 preflight remains the database identity check.
- Production startup requires an OTP delivery implementation. Mock delivery is available only under isolated local/test profiles. Startup rejects synthetic flags outside their allowed profiles. Logout records revocation once, `/api/auth/me` is non-cacheable, and concurrent quote document preparation returns the stored artifact scoped to the borrower. V9 settlement rules and session duration stay as approved.
- **Verification.** Final in-memory regression passed 80 tests and skipped 15 PostgreSQL-only cases. A disposable PostgreSQL 18.7 run on 55449 executed 94 tests with 93 passes, one configuration-test failure and zero skips. All five previously skipped OTP concurrency cases and both V9 ownership, replay and concurrent-settlement tests passed. The configuration test inherited the suite datasource. After isolating its test configuration, the focused verification passed all 11 tests with that environment variable set and packaged the backend. Windows PostgreSQL stalled during disposable database reset, so the corrected full PostgreSQL suite still needs a Linux run. Launcher readiness checks passed for healthy, unhealthy and exited processes. `backend-regression.yml` runs both regression modes and fails on any PostgreSQL skip. The remote workflow and branch-protection setting are pending.
- **Distributed abuse protection pending.** Before multi-instance production, agree on shared atomic send/verify limits per normalized mobile, trusted-edge network and service-wide budgets. Define limits, expiry, alerting and fail-closed behavior during limiter outages. Verify shared counters across replicas and restarts. Keep the existing challenge attempt limits and single-use semantics.
- **Production data rollout pending.** Approve a production migration manifest and a separate migration owner and least-privilege runtime role. Default Flyway discovers V1–V2. The V3–V9 local migrations and grants require explicit review before any production adoption. Rehearse on a protected restore, validate Flyway history and checksums, verify retained account/document/ledger counts and hashes, then test restricted grants, readiness, recovery and rollback. Keep runtime Flyway disabled for an independently migrated release. The persistent development target remains 55439.

### BE-09B Flutter quality and UI/UX hardening

The Home dashboard distinguishes applications waiting for activation, active loans, payments awaiting confirmation and closed loans. While an exposure blocks new borrowing, the gradient card labels the server's remaining credit as unused credit and explains how reserved and outstanding principal are counted. Next EMI amounts, due dates and actions use the persisted schedule and payment status. Pending transactions offer status refresh using the existing read endpoint. Opening payment from Home returns to Home and reloads servicing after the route closes.

Session storage uses a shared serialized write path with conditional removal of expired tokens. Startup, direct Home entry and OTP sign-in use the same named borrower destination. Invalid password, request timeout, expired session and service unavailability have distinct messages. A transient failure during restoration offers retry and retains the token. The synthetic feature flags and server contracts retain their existing meaning.

| Source audit | Checked |
| --- | --- |
| ETF-001–003 | Landing and legal routes, back navigation and scroll restoration |
| ETF-004–009 | Login and OTP, registration and recovery purpose boundaries, password completion |
| ETF-010–014 | Personal details and PAN, eligibility loading and result states, update and recheck handoff |
| ETF-015–022 | Face instructions, capture and result, verification checklist, Aadhaar and result, address and bank forms |
| ETF-023–027 | Quote selection, review, schedule, disclosures and application confirmation |
| ETF-028–031 | Credit and exposure states, history and schedule, profile navigation |
| ETF-032–035 | Inbox and account deletion routes, synthetic payment review, pending refresh and terminal results |

The audit used the 35-view inventory with the original site map, local reference images, Flutter routes and shared components. Existing accepted design remains the reference. Fixture renders verify the changed layouts. Live browser and physical Android acceptance are separate.
**Verification.** All 115 regression cases passed across the 105-pass full run and successful reruns of the two suites whose Windows test processes closed before loading. The payments-enabled Home-to-EMI review and return passed separately. Ten synthetic PNG renders were inspected at 320 or 390 logical pixels. The narrow coverage used 1.5× text, with Tab and Enter exercised against each dashboard state. The visual comparison resolved a split credit amount, clipped OTP tiles and broken label wrapping in narrow repayment rows. Flutter analysis reported zero errors and warnings, with 54 Material import deprecation notices from Flutter 3.50.1. Local renders are under `etf-loans-flutter/build/be09b-captures/`. Integrated Chrome and device acceptance for BE-09B are pending.

### BE-09C integration and deployment readiness

**Implemented.** Spring now requires an explicit environment. Hosted QA and production require a real OTP adapter binding, explicit database credentials, exact HTTPS browser origins, and operator-managed schema preparation. Production requires TLS to Spring and rejects unencrypted requests even when a forwarded header claims HTTPS. Render selects hosted QA. Hosted Flutter uses a direct HTTPS API origin with fixtures disabled. Android release requires a separate, fingerprint-verified signing key and denies cleartext. Existing debug QA signing and loopback fixtures remain available.

**Verified.** The focused backend run passed 54 tests, with five PostgreSQL-only OTP cases skipped and zero failures. Five Flutter deployment tests and the existing Android QA define-file test passed. Gradle `:app:preReleaseBuild` rejected missing production signing credentials as intended. Signed artifacts and a live hosting topology remain to be verified. V1–V9, the 55439 database, credentials, 720-hour session setting and financial records were preserved.

**Release gates.** Hosted rollout requires approved sandbox/live provider adapters, TLS and secret provisioning, production Android signing and artifact/device acceptance, and the DB-01 schema assessment. DB-01 owns database relocation. Payment callbacks, live reconciliation, lender execution and disbursement require approved contracts and separate implementation and acceptance. [REST contract](API-CONTRACT.md) · [Deployment runbook](DEPLOYMENT.md) · [Integration requirements](INTEGRATION-READINESS.md)

### INT-01A zero-cost provider integration foundation

Spring validates synthetic, provider-sandbox and production configuration independently of the existing BE-09 database and transport safeguards. The Windows setup utility provides separate DPAPI credential files for Twilio and each Cashfree product. Firebase preparation uses the Spark client configuration and project ID. Existing borrower routes still use their synthetic implementations. Provider acceptance starts with Twilio trial delivery and Secure ID fixture checks, then Payments and Payouts sandbox verification and FCM. BE-09D evidence and DB-01 remain gates for database-backed provider rollout. [Zero-cost plan and setup commands](ZERO-COST-INTEGRATION-PLAN.md) · [Adapter/API mapping and release requirements](INTEGRATION-READINESS.md)

### INT-01B Twilio Verify OTP authentication

**Implemented.** Spring starts and checks Twilio Verify SMS challenges through the existing borrower authentication endpoints. It uses the approved trial recipient in sandbox and requires a matched provider approval before issuing a borrower session or password grant. The app challenge retains its purpose, credential fingerprint and attempt budget when Twilio reuses the verification SID. The DPAPI helper now stores the Verify Service SID and loads credential values for the backend process. The existing account keys, session format, schema and Flutter screens are preserved.

**Verified locally.** The isolated backend regression passed 102 tests with zero failures and 15 PostgreSQL-only skips. Mocked cases cover both Verify operations, approval, incorrect and expired codes, resends, replay, concurrent checks, provider errors and environment guards. The Dart analysis server reported zero errors, zero warnings and 54 informational diagnostics across 101 application, test and tool files. Windows denied the Flutter widget-test launcher access to the SDK cache and denied the dummy DPAPI export access to the private vault. Both PowerShell scripts parsed successfully.

**Reported after INT-01B.** Live SMS OTP login succeeded. The subsequent reports of missing registration SMS and unavailable eligibility were investigated in INT-01D. Cashfree and Firebase remain separate integrations.

**Changed Flutter files.** App entry and core `main.dart`, `app_routes.dart`, `app_errors.dart`, `analysis_options.yaml`. Authentication and servicing `login_screen.dart`, `otp_verification_screen.dart`, `home_screen.dart`, `borrower_dashboard.dart`, `borrower_account_tabs.dart`, `borrower_payment_pages.dart`, `authentication_service.dart`, `borrower_session.dart`, `api_borrower_payments.dart`, `api_loan_quote_service.dart`, `loan_servicing.dart`. Shared layout and analyzer cleanup `borrower_detail_row.dart`, `custom_widgets.dart`, `loan_review_screen.dart`, `loan_pdf_file_native.dart`, `android_face_frame.dart`. Tests `phase02_authentication_test.dart`, `borrower_dashboard_test.dart`, `borrower_payment_pages_test.dart`, `android_face_capture_test.dart`.

### INT-01D and DB-01 provider stabilization and PostgreSQL consolidation

**Authentication.** Registration deliberately suppresses delivery for a password-enabled account and returns the same code-request response as an eligible registration. The OTP screen now uses conditional delivery wording and links existing borrowers back to sign-in. Password grant verification and completion enforce the distinct registration and recovery account policies. A valid password login with a recipient outside the Twilio trial allowlist returns service unavailable. The ten-digit input and Twilio E.164 conversion, unique mobile constraint, challenge binding and session contracts are preserved.

**Providers.** The Twilio launch previously switched off synthetic eligibility and the other local features. The launcher now keeps the synthetic feature selections independent of OTP. The backend prohibits mock OTP and demo access when Twilio is selected, and hosted QA and production still reject synthetic providers. The local modes report `local-synthetic` and `local-hybrid`. [Windows startup and acceptance](LOCAL-DEVELOPMENT-WINDOWS.md#int-01d-local-provider-modes)

**Database.** PostgreSQL 18.7 on 55439 previously served the Spring backend at 8089. Logical archives for its two BE-08 databases and six existing ETF-related databases on 5432 were verified on D:. Staging and post-promotion checks matched 586 rows of data digests and catalog evidence per restored database. Both BE-08 databases preserve 19 public tables, 53 indexes, 17 foreign keys, zero sequences and successful Flyway V1–V9 history. `etf_borrower_dev` preserved 11 users, 9 profiles, 6 loan applications, 21 installments, 10 payment attempts and 22 notifications at cutover. `etf_be08_rehearsal` preserved 22 users at cutover before its new test fixtures were created. The Windows service on 5432 now serves both databases. The retired 55439 source data directory and source role archive remain available for recovery. [Backup location and rollback](LOCAL-DEVELOPMENT-WINDOWS.md#db-01-consolidation-and-rollback)

**Historical checkpoints.** QA-05A, QA-06A and QA-07A source copies on ports 55435, 55437 and 55438 were backed up and restored on 5432 as distinct archive databases. Their 9, 11 and 15 tables, respectively, matched row digests, schema, grants and ownership. The V6 `etf_loans_device` archive remains separate from the pre-existing database of that name on 5432. The archive roles have no login or superuser privileges.

**Acceptance.** The full synthetic rehearsal passed 131 HTTP checks on 5432. The hybrid API started on the consolidated database with the existing DPAPI Twilio configuration. The hybrid Spring context returned the expected synthetic credit score and limit with Twilio selected as its OTP adapter. Flutter passed 42 targeted widget and API tests. Analysis found zero errors and warnings and 54 existing Material import deprecation notices. A new interactive Twilio sign-in and eligibility check remain pending.

**DB-01 final regression.** Windows PostgreSQL fixture logs recorded backend access violations (`0xC0000005`) before WAL replay. The 5432 service log recorded recovery at the times of the previous 60 regression errors. The Windows event review found no matching PostgreSQL faulting-module event. The precise cause of the native exception remains unknown. The rerun used PostgreSQL 18.7 in Ubuntu WSL, five fresh loopback fixture databases on 55449, one Maven JVM with sequential tests, and the cached Mockito agent loaded at JVM startup. It passed 120 tests across 20 fresh reports, with zero failures, errors, or skips. Authentication, eligibility, loan acceptance, payments and V9 integrity ran. The fixture listener stopped cleanly. The scoped runtime and operator logins on 5432 passed. All 15 entries across the four original backup manifests matched, and the retired 55439 data directory reported a clean shutdown. [Rollback runbook](LOCAL-DEVELOPMENT-WINDOWS.md#db-01-consolidation-and-rollback)

### FCM-01 Android Firebase Cloud Messaging foundation

The downloaded Firebase Android client matches `com.example.etf_loans`. Its config lives at the ignored `etf-loans-flutter/android/app/src/debug/google-services.json`. The Android debug app requests notification permission when configured and keeps the current FCM token in memory for local debugger access. Foreground delivery and notification taps show generic in-app confirmations. Android posts background notifications to the system tray. The Flutter background handler records a generic debug event. Taps resume the app through its existing session and route handling. Production push and authenticated inbox routing are deferred. [Firebase setup](https://firebase.google.com/docs/flutter/setup) · [Receive messages](https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages)

**POCO F4 acceptance.** Connect USB debugging and confirm `adb devices` lists `<device-serial>`. FCM testing can start from the welcome screen. For a borrower sign-in smoke test, run `.\start-be08.ps1 -ApiOnly` from the repository root and leave it running. Add `-TwilioVerify` for the hybrid API when checking the approved Twilio trial recipient.

```powershell
adb -s <device-serial> reverse tcp:8080 tcp:8089
Set-Location .\etf-loans-flutter
cmd /c flutter run -d <device-serial> --no-pub --start-paused --dart-define=API_BASE_URL=http://127.0.0.1:8080 --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true --dart-define=SYNTHETIC_LOAN_SERVICING=true --dart-define=SYNTHETIC_PAYMENTS=true
```

1. Open the local DevTools debugger from the `flutter run` session. Set a breakpoint on the token assignment in `FirebaseMessagingService._updateToken`, resume, and allow notifications on the phone. If permission was denied, enable it in Android app settings and relaunch. At the breakpoint, copy the `token` variable directly to the authorized Firebase Console and resume. Keep the token out of terminal output, screenshots, chat, and files. Clear clipboard history after use.
2. In the matching Spark project, compose a Firebase Notification message with generic test text. Select **Send test message**, enter the token, and select **Test**. Choose another test send for each app state. [Firebase Console test steps](https://firebase.google.com/docs/cloud-messaging/flutter/get-started#send_a_test_notification_message)
3. With the app foregrounded, verify **New notification received.** With the app backgrounded, verify the tray notification and tap it to see **Notification opened.** Repeat from a terminated app without using Android **Force stop**. Verify opening the app still follows normal session restoration or sign-in.

**Automated Flutter verification.** Analysis found zero errors or warnings and 54 existing informational diagnostics. The full widget run passed 119 tests, including both FCM tests. The Windows test process disconnected while loading `phase06b_verification_test.dart`. All four tests in that suite passed on the isolated rerun, for 123 passes across both runs. The unoptimized debug web bundle built successfully.

**Android configuration verification.** The generated debug resources match the downloaded app and sender IDs. The merged manifest includes `POST_NOTIFICATIONS` and the Firebase initialization provider. The optional Google Services task passed for the profile variant with an empty Firebase resource set.

**APK status.** Debug Dart and Android plugin compilation and Android resource processing succeeded. APK packaging remains blocked by Windows CMake and Ninja access violations, including `0xC0000005`, in the app and JNI native tasks. The retry used JDK 17, one Gradle worker and process-local Kotlin settings. The existing Gradle, NDK and ABI settings were preserved. The existing debug APK predates FCM-01.

**Device status.** ADB listed no connected device during development. Live Firebase initialization, the Android 14 permission prompt, device token issuance, and console delivery remain pending.

### FCM-02 Firebase backend messaging and Cashfree reconciliation

The Android client package `com.example.etf_loans` and Firebase Admin service account both match `etf-loans-qa`. The validated Android JSON is in the ignored `android/app/src/debug` source set. The Admin JSON is stored with Windows DPAPI under the existing private local vault. Both originals remain in Downloads. Load scopes the plaintext to the command process and restores the previous environment afterward. The Java 17 backend uses Firebase Admin 9.11.0 for optional local QA initialization. The adapter sends a generic inbox alert with a five-minute TTL and returns a distinct outcome for definitively unregistered tokens. Initialization and delivery diagnostics omit credentials, registration tokens and provider exception text. Firebase initialization and delivery do not modify the inbox or financial transactions.

```powershell
.\tools\provider-credentials.ps1 -Action Setup -Product FirebaseAdmin -ServiceAccountFile "$env:USERPROFILE\Downloads\<service-account-file>.json"
.\tools\provider-credentials.ps1 -Action Check -Product FirebaseAdmin
.\tools\provider-credentials.ps1 -Action Load -Product FirebaseAdmin -Run { .\start-be08.ps1 -ApiOnly }
.\tools\cf05a-payouts.ps1 -Action ReconcileAll -Port 55450 -WorkerCredentialFile .\.local-dev\persistent-dev\cf05a-fixture-worker.clixml
```

Package the updated backend JAR before loading credentials. Start with the local API stopped so the newly launched Java process inherits the Firebase settings.

**Cashfree verification.** Restarted the existing disposable WSL fixture on port 55450. `ReconcileAll` checked one record and returned `SUCCESS/COMPLETED (confirmed)`. The fixture was stopped afterward. No new transfer was submitted. Port 5432 was untouched.

**Regression.** The isolated Maven suite passed 127 tests, including six Firebase tests, with 16 skipped. Maven used an in-process test run after a Windows fork crash. All 132 Flutter tests passed. Flutter analysis reported zero errors, zero warnings and 54 informational diagnostics. Existing generated Android debug resources match the restored configuration. A separate local process initialized Firebase Admin with the real DPAPI-backed QA credential. Live push and physical-device acceptance remain pending.

**V11 approved for disposable use.** The V11 migration and optional backend feature are restricted to a new PostgreSQL cluster on port 55451. Its database uses the name `etf_cf05a_fixture` because the unchanged V10 migration requires that name. The earlier fixture on port 55450 and the authoritative V9 database on port 5432 were left untouched by this continuation.

- The authenticated `GET`, `PUT`, and `DELETE /api/borrower/push-device` routes use the bearer session and borrower identity. `GET` returns the current generation or null, `PUT` accepts the token and expected generation, and `DELETE` requires the generation as a query parameter. Each session has one device binding. The server uses AES-256-GCM with session and generation as authenticated context, plus a separate HMAC-SHA-256 fingerprint key. DPAPI stores both keys privately and provisioning refuses to replace them. Logout, session expiry and definitive FCM unregistration invalidate routing. Android debug registration serializes session transitions and retains a secure rotation marker across restarts. It waits for native token rotation before binding to another account.
- V11 adds committed inbox events for existing application submission, cancellation and disbursement. Eligibility decisions and EMI payment outcomes use their existing notices. Optional reminders cover the next unpaid installment with no pending payment, at a configured lead time of zero to seven calendar days in Asia/Kolkata. The lead time defaults to disabled until a cadence is selected. Updated inbox clients request the new kinds with `includePushEvents=true`. The default inbox response remains compatible with older clients.
- The worker polls committed inbox rows and uses PostgreSQL `SKIP LOCKED` to claim each device delivery once. It retries explicit 429 or 503 responses at most three application attempts with backoff and `Retry-After` support. Ambiguous failures and expired in-flight claims are discarded. Alerts contain only a generic inbox prompt. A provider failure leaves loan and payment transactions unaffected. For rollback, disable registration and dispatch while retaining V11 tables, the inbox compatibility filter and existing history.

**Disposable startup.** From the repository root, initialize the separate cluster once with `wsl -d Ubuntu -- env FCM02_PG_BIN=/path/to/postgresql/bin bash tools/fcm02-fixture.sh init`. The current machine used `<local PostgreSQL bin directory>`. Run these commands in Windows PowerShell 5.1. The normal launcher for port 5432 does not run V11.

```powershell
wsl -d Ubuntu -- bash tools/fcm02-fixture.sh start
.\tools\fcm02-local.ps1 -Action Test -FullRegression
.\tools\provider-credentials.ps1 -Action Check -Product FirebasePushKeys
Push-Location .\etf-loans-backend
cmd /c mvn -o -DskipTests package
Pop-Location
.\tools\fcm02-local.ps1 -Action Run
```

Use `-Action Setup -Product FirebasePushKeys` with the credential helper on first setup. The API listens on loopback port 8091 and runs without a live sender by default. Add `-LiveFirebase` only for a fixture containing authorized device registrations. Set `-ReminderDays` only for a selected reminder window. For authorized Android debug QA, reverse device port 8080 to host port 8091 and run Flutter with `--dart-define=API_BASE_URL=http://127.0.0.1:8080 --dart-define=ETF_PUSH_ENABLED=true`. Stop the disposable cluster with `wsl -d Ubuntu -- bash tools/fcm02-fixture.sh stop` after the API exits.

**Continuation verification.** Flyway applied V1–V9, then V10 and V11 on port 55451 and validated all 11 checksums. The test retained its seeded V9 borrower and inbox row. The full isolated backend run passed 138 tests with 16 skipped, including seven passing V11 PostgreSQL tests. The packaged API returned HTTP 200 for health and HTTP 401 for anonymous device access with live Firebase disabled. Flutter passed 136 tests across the main run and isolated reruns after two Windows suite-launch disconnects. Dart analysis reported zero errors, zero warnings and 54 informational diagnostics. The JavaScript web build passed with the push flag enabled. Windows DPAPI provisioning and the key-file check passed. The API and disposable cluster were stopped after verification. Live Android delivery still requires an authorized device registration.

**Continuation files.** Backend migration `V11__Borrower_push_notifications.sql`. Backend code `AuthenticationEnvironment.java`, `BearerSessionFilter.java`, `PushNotificationConfiguration.java`, `BorrowerPaymentController.java`, `PushDeviceController.java`, `PushDeviceService.java`, `PushTokenCipher.java`, `PushDeliveryWorker.java`, `FirebasePushDelivery.java`, `LoanAcceptanceRepository.java`, and `LoanAcceptanceService.java`. Flutter `main.dart`, `firebase_messaging_service.dart`, `push_registration_sync.dart`, `borrower_session.dart`, `borrower_inbox_entry.dart`, `borrower_inbox.dart`, and `api_borrower_payments.dart`. Tests `Fcm02PostgresTests.java`, `PushDeviceHttpTests.java`, `FirebaseMessagingConfigurationTests.java`, `AuthenticationEnvironmentTests.java`, `LoanAcceptanceServiceTests.java`, and `push_registration_sync_test.dart`. Tooling `fcm02-fixture.sh`, `fcm02-runtime-grants.sql`, `fcm02-local.ps1`, and `provider-credentials.ps1`.

The implementation uses the documented Java Admin initialization, send and unregistered-token contracts. [Admin setup](https://firebase.google.com/docs/admin/setup) · [Message sending](https://firebase.google.com/docs/cloud-messaging/send/admin-sdk) · [Registration management](https://firebase.google.com/docs/cloud-messaging/manage-tokens)

### FCM-03 Firebase Crashlytics for Android QA

Crashlytics 6.1.0 and the Android Crashlytics Gradle plugin 3.0.8 use the existing Firebase Core and Messaging releases. Automatic upload stays off. Only a debug Android build with the `etf-loans-qa` configuration, `ETF_ENV=local`, `USE_MOCK_AUTH=true`, `ETF_CRASHLYTICS_ENABLED=true` and an HTTP loopback or emulator-host API origin installs the Dart reporter and submits pending reports on launch. Explicit submission keeps any opt-in from persisting across build changes. Release builds reject Crashlytics QA flags. Web and profile builds do not start the reporter.

The Flutter framework and uncaught asynchronous hooks preserve the original handlers. Crashlytics receives a fixed category and filtered app-owned VM code frames. Exception messages, arbitrary stacks, error detail collectors, API bodies, account identifiers and custom logs are excluded. Analytics collection and automated mapping uploads stay disabled. Use a fresh install on an authorized QA device and use synthetic records only. The Android SDK can retain unsent native reports when collection is disabled and upload them later if enabled. Dart filtering applies to reports submitted by the Dart hooks. [Firebase collection controls](https://firebase.google.com/docs/crashlytics/android/customize-crash-reports#enable-opt-in-reporting)

**Manual acceptance.** Select `etf-loans-qa`, open Crashlytics and select the Android app `com.example.etf_loans`. From `etf-loans-flutter`, use the separate debug entry point on an authorized device:

```powershell
cmd /c flutter run -d <device-serial> --no-pub -t lib/main_crashlytics_test.dart --dart-define=ETF_ENV=local --dart-define=USE_MOCK_AUTH=true --dart-define=ETF_CRASHLYTICS_ENABLED=true --dart-define=ETF_CRASHLYTICS_TEST=true
```

Tap **Send QA test crash** once, then reopen the installed app from the launcher and wait for the report to appear in Firebase Console. The test screen waits for a button press after each launch. Use the regular entry point with the collection flags and omit `ETF_CRASHLYTICS_TEST` for normal QA runs. A default debug build leaves collection off. [Firebase test instructions](https://firebase.google.com/docs/crashlytics/flutter/test-implementation)

**Changed files.** Flutter `pubspec.yaml`, `pubspec.lock`, `main.dart`, `main_crashlytics_test.dart`, `firebase_app.dart`, `firebase_messaging_service.dart`, `crashlytics_reporting.dart`, and `crashlytics_reporting_test.dart`. Android `settings.gradle.kts`, `app/build.gradle.kts`, and `AndroidManifest.xml`.

**Verification.** Dart analysis reported zero errors, zero warnings and 55 informational diagnostics. All 139 Flutter tests passed across the main run and isolated reruns after two Windows suite-load disconnects. The JavaScript web build passed with the QA flags enabled. Android Gradle processed Google Services, injected the Crashlytics build ID and merged the debug manifest with automatic upload disabled. APK and Firebase Console acceptance remain pending on an authorized QA device.

### ANDROID-01 Android build environment stabilization

**Diagnosis, 9 Dec 2026.** The historical CMake stderr files identify SDK `ninja.exe` 1.10.2 crashing during `-t recompact` in the app's x86_64 compiler ABI probe and `-t restat build.ninja` in JNI's ARM64 generation. A separate November build reached the ARM64 `libdartjni.so` link and Clang reported that its linker terminated by signal. November Flutter logs also record a child launch denied by Windows and `0xC0000005` at `:app:compileFlutterBuildDebug`. Windows Application events contained a `RADAR_PRE_LEAK_64` record for `dart.exe` and no matching crash record for the native tools. The lower-level causes of those access violations remain unverified.

**Current build.** The signed QA build initially failed at `:camera_android_camerax:compileDebugKotlin`. Kotlin's incremental file cache attempted to relativize plugin source paths on `C:` against the Android project on `D:` and threw `different roots`. A Kotlin daemon also exited with `0xC0000005`. The process-local retry applies JDK 17, one Gradle worker, in-process Kotlin and disabled Kotlin incremental compilation. After the Flutter launcher failed to start Gradle, the next attempt invoked the existing Gradle wrapper directly, retaining the QA certificate check and existing ARM64 profile. Local evidence is in `.local-dev/android-01-build.log` and `.local-dev/android-01-gradle.log`.

**Native build evidence.** The direct wrapper passed the Kotlin task and the Flutter build. Allowing normal dependency resolution supplied two pinned Kotlin serialization JARs missing from the offline cache. The next failure was `:app:configureCMakeDebug[arm64-v8a]`. SDK Ninja could not create the `cmd.exe` child for Clang's CMake test link and Windows returned error 5. Standalone Clang linked the same target directly and through CMD, and an isolated Ninja-to-CMD link passed. The exact generated CMake arguments also completed directly in the existing ARM64 build directory. The generated batch wrapper independently exited with `0xC0000005`. No event or permission evidence identified the underlying Windows fault. The failed CMake probe output was preserved in `.local-dev/android-01-cmake-error.log`.

**Environment and device.** Flutter 3.50.1 and Dart 3.14.0, AGP 9.1.1, Gradle 9.3.1, Java 17.0.12, Build Tools 36.0.0, NDK 28.2.13676358, CMake 3.22.1 and Ninja 1.10.2 were inspected. Both installed SDK copies launched CMake and Ninja. The system and project drives had 14.5 GiB and 175.9 GiB available. The signing helper required normal access to its existing private lock and DPAPI material. ADB 37.0.1 reported the POCO F4 `<device-serial>` as an authorized Android 14 device. Its installed `com.example.etf_loans` has the pinned QA signing certificate. [AGP compatibility](https://developer.android.com/build/releases/agp-9-1-0-release-notes)

**Build and APK verification, 10 Dec 2026.** The resumed build stopped at `:app:configureCMakeDebug[arm64-v8a]` when CMake on `D:` returned `0xC0000005`. A standalone Ninja invocation from that SDK also returned `0xC0000005`. The byte-identical CMake and Ninja on `C:` launched successfully. A temporary project-local `cmake.dir` override and process-local PATH entry selected that installed copy for the retry. The retry preserved the selected Android SDK and NDK, reused 177 tasks, executed 33 tasks, and completed native linking, QA signing and `:app:assembleDebug` in 1m 26s. `local.properties` was restored byte-for-byte. The underlying Windows exception remains unexplained. [CMake configuration](https://developer.android.com/studio/projects/install-ndk)

The verified APK is `etf-loans-flutter/build/app/outputs/flutter-apk/app-debug.apk` (92,891,473 bytes, SHA-256 `D860930C8A8223193022613A5EA8B8295308DA9AD5F9D77EEDD84AF2911A2B47`). It contains debug ARM64 package `com.example.etf_loans` version `1.0.0` (code 1), the pinned QA signer, matching Firebase QA project/app/sender resources, notification permission, the Crashlytics build ID and automatic Crashlytics collection disabled. See `.local-dev/android-01-gradle-resume.log` and `.local-dev/android-01-gradle-alternate-cmake.log`. ADB listed no device on 10 Dec. Installation, FCM delivery and Crashlytics Console acceptance remain pending device reconnection.

**Device acceptance commands.** From the repository root, start `./start-be08.ps1 -ApiOnly` if the smoke test needs the existing V9 backend. The default QA APK supports the FCM-01 console test from the welcome screen. Launch, grant notification permission and attach a debugger from `etf-loans-flutter` using `cmd /d /c flutter attach -d <device-serial> --app-id com.example.etf_loans` for the FCM-01 token workflow above.

```powershell
adb -s <device-serial> reverse tcp:8080 tcp:8089
adb -s <device-serial> install -r .\etf-loans-flutter\build\app\outputs\flutter-apk\app-debug.apk
adb -s <device-serial> shell am start -n com.example.etf_loans/.MainActivity
```

For Crashlytics Console acceptance, build the separate FCM-03 QA entry point with the same signing certificate. Use an authorized device with synthetic data, repeat the install and launch commands, and follow the FCM-03 send and relaunch steps. Backend-bound FCM-02 delivery requires its separately approved isolated fixture.

```powershell
$env:JAVA_HOME = '<JDK directory>'
$env:JAVA_OPTS = '-Dorg.gradle.project.kotlin.compiler.execution.strategy=in-process -Dorg.gradle.project.kotlin.incremental=false'
$cmake = (Join-Path $env:LOCALAPPDATA 'Android/Sdk/cmake/3.22.1').Replace('\', '/')
$localProps = (Resolve-Path .\etf-loans-flutter\android\local.properties).Path
$original = [IO.File]::ReadAllBytes($localProps)
if ((Get-Content -LiteralPath $localProps -Raw) -match '(?m)^\s*cmake\.dir\s*=') {
    throw 'Review the existing local CMake setting before overriding it.'
}
$originalPath = $env:PATH
$env:ETF_ANDROID01_MODE = 'crashlytics'
try {
    $env:PATH = "<Windows System32 directory>;<Git cmd directory>;$cmake/bin;$originalPath"
    [IO.File]::AppendAllText($localProps, "`r`ncmake.dir=$cmake`r`n")
    powershell.exe -NoProfile -File .\.local-dev\android-01-qa-build.ps1 -Action Build
    if ($LASTEXITCODE -ne 0) { throw 'QA build failed.' }
} finally {
    [IO.File]::WriteAllBytes($localProps, $original)
    $env:PATH = $originalPath
    Remove-Item Env:ETF_ANDROID01_MODE
}
```

### CF-01 and CF-02 Cashfree sandbox foundation and verification

**CF-01, validated with an account blocker.** The existing DPAPI helper loads Secure ID and Payouts under independent Spring sandbox prefixes. Child-process inheritance and restoration of process environment variables were verified. Both vault files are readable, but they contain the same client ID and secret. The Spring startup check rejects a reused secret when both products are enabled. The read-only Payouts V2 transfer status lookup reached the sandbox and returned HTTP 404, `transfer_id_not_found`, for the documented sample ID. This confirms access to the lookup from the current machine. No transfer was initiated. [Cashfree Payouts Get Transfer Status V2](https://www.cashfree.com/docs/api-reference/payouts/v2/transfers-v2/get-transfer-status-v2)

**CF-02, blocked.** Secure ID PAN and synchronous bank verification each returned HTTP 400, `invalid_request` (`validation_error`), “Verification Suite is not enabled for this account” with documented examples. Borrower verification continues to use its existing synthetic paths in local synthetic and Twilio hybrid modes. Cashfree adapter wiring and sandbox outcome tests are pending independent API access. Sandbox results must be restricted to disposable test borrowers and must never grant genuine verification. [Cashfree Secure ID quickstart](https://www.cashfree.com/docs/api-reference/vrs/getting-started)

**Local commands.** Run these from Windows PowerShell at the repository root.

```powershell
.\tools\cashfree-sandbox-check.ps1
.\start-be08.ps1 -ApiOnly
.\start-be08.ps1 -TwilioVerify
```

Run one launcher mode at a time. Use `.\start-be08.ps1 -Stop` before switching a tracked backend. Product-specific DPAPI loading uses `.\tools\provider-credentials.ps1 -Action Load -Product CashfreeSecureId -Run { <backend startup> }` or `CashfreePayouts`. PostgreSQL 5432 remains the primary database.

**Manual acceptance.** In the Cashfree sandbox dashboard, enable Secure ID PAN and bank verification and confirm the Secure ID egress IP allowlist. Save the distinct Secure ID credentials with `.\tools\provider-credentials.ps1 -Action Setup -Product CashfreeSecureId`. Run `.\tools\cashfree-sandbox-check.ps1 -Check Pan` and repeat with `-Check Bank`. Once each endpoint is accessible, use documented success and failure fixtures and a disposable borrower database for end-to-end acceptance.

**Regression.** The in-memory backend suite passed 106 tests with 15 PostgreSQL-only tests skipped. The 16 focused provider tests passed, including the new sandbox environment variable test. All 14 targeted Flutter onboarding and verification tests passed. The disposable WSL PostgreSQL 18.7 instance started and shut down cleanly, but Windows was refused on the fixture port 55449, so the PostgreSQL suite did not rerun. The primary listener remained on 5432.

### CF-05A Cashfree Payouts V2 sandbox

**V9 findings.** V6 bank verification records synthetic evidence without a beneficiary or bank-account binding. V7 records borrower submission and fixes application status to `submitted`. V8 links an accepted quote to a synthetic loan when the restricted local operator activates it. Its unique application reference protects loan creation, but it cannot reserve or reconcile an external transfer before activation. V9 payment attempts reference an existing loan and installment and capture repayments. Flutter currently displays application submission and synthetic loan activity.

**Approved additive migration.** V10 is restricted to the disposable loopback database `etf_cf05a_fixture`. No backfill is needed. The authoritative borrower database remains outside the approved scope.

| Proposed object | Columns and constraints |
| --- | --- |
| `cashfree_sandbox_beneficiaries` | `profile_id UUID` primary key and foreign key to `borrower_profiles(id)`, `beneficiary_id VARCHAR(50)` unique and non-null, `fixture_key TEXT NOT NULL`, `created_at TIMESTAMPTZ NOT NULL`. A unique `(profile_id, beneficiary_id)` pair supports the ownership foreign key. The fixture key resolves to an allowlisted Cashfree test instrument. |
| `cashfree_sandbox_disbursements` | `application_id UUID` primary key, `profile_id UUID NOT NULL`, and `beneficiary_id VARCHAR(50) NOT NULL` with composite foreign keys to the owned application and fixture beneficiary. `transfer_id VARCHAR(40)` unique and non-null with the Cashfree format constraint, `cf_transfer_id TEXT` nullable and unique, `amount_paise BIGINT NOT NULL CHECK (amount_paise >= 100)`, and `currency CHAR(3) NOT NULL CHECK (currency = 'INR')`. Persist `approved_by NAME`, `approved_at TIMESTAMPTZ` and `updated_at TIMESTAMPTZ` as non-null, with nullable `provider_status TEXT`, `provider_status_code TEXT`, `provider_updated_at TIMESTAMPTZ`, `last_checked_at TIMESTAMPTZ`, and `activated_at TIMESTAMPTZ`. Constrain the internal `state` to `authorized`, `submitting`, `uncertain`, `pending`, `confirmed`, `failed`, `rejected`, or `reversed`. |

**Authorization and recovery.** Approval uses the restricted PostgreSQL operator. Under the existing application advisory lock, the operator validates ownership, the reservation, accepted quote and due date, then commits the net proceeds and unique transfer reference before contacting Cashfree. An atomic state transition claims submission. Later invocations query the same reference after timeouts, ambiguous responses, duplicates or lookup misses. Database triggers guard activation, cancellation and repayments on payout-bound applications. Activation and installment creation commit together after a matching status lookup. A later reversal preserves the existing financial records, holds repayments and requires an operator disposition.

**Verified provider contract.** Payouts V2 uses `2024-01-01` and product-specific headers on `https://sandbox.cashfree.com/payout`. Beneficiary creation and retrieval use `POST /beneficiary` and `GET /beneficiary?beneficiary_id=…`. Verify the retrieved beneficiary belongs to the fixture and is available for payouts. Standard transfer uses asynchronous `POST /transfers`. Reconcile with `GET /transfers?transfer_id=…`. Cashfree identifies confirmed credit with `SUCCESS` and `COMPLETED`, while `SUCCESS` with `SENT_TO_BENEFICIARY` is still awaiting credit. Retain the provider codes and leave unknown or ambiguous outcomes for reconciliation. [Create beneficiary](https://www.cashfree.com/docs/api-reference/payouts/v2/beneficiary-v2/create-beneficiary-v2) · [Get beneficiary](https://www.cashfree.com/docs/api-reference/payouts/v2/beneficiary-v2/get-beneficiary-v2) · [Standard transfer](https://www.cashfree.com/docs/api-reference/payouts/v2/transfers-v2/standard-transfer-v2) · [Transfer status](https://www.cashfree.com/docs/api-reference/payouts/v2/transfers-v2/get-transfer-status-v2)

**Remaining acceptance.** Borrower-facing payout status and a deployed webhook remain outside the operator-only disposable fixture. A future live webhook requires a registered HTTPS V2 endpoint, signature verification over the timestamp and raw body using the oldest active secret, replay protection, idempotent processing, and a status lookup before financial updates. Authoritative database migration and production access require separate approval. [Sandbox fixtures](https://www.cashfree.com/docs/payouts/payouts/integrations/data-to-test) · [Payouts V2 webhooks](https://www.cashfree.com/docs/api-reference/payouts/v2/webhooks/webhooks-v2)

**Fixture startup.** Compile the backend with `mvn -o -DskipTests compile` under `etf-loans-backend`. On an empty disposable PostgreSQL instance at loopback port 55450, provision `etf_cf05a_fixture`, `cf05a_admin` for the migration test, and the password-authenticated `borrower_dev_operator`. Run `Cf05aPostgresTests` with `ETF_CF05A_VERIFY=true` and the fixture admin credential in the process environment. Apply `tools/cf05a-fixture-grants.sql` to that database. From the root, run `./tools/cf05a-payouts.ps1 -Action Approve -Borrower <fixture-uuid> -Application <fixture-uuid>`, then `Submit` and `Reconcile` with the same arguments. Submit and reconciliation load Payouts-only DPAPI credentials. `./start-be08.ps1 -ApiOnly` remains the synthetic API startup command.

**Sandbox evidence, 9 Dec 2026.** Cashfree beneficiary creation and verification succeeded for the published bank fixture. One INR 1.00 standard transfer was submitted with HTTP 200. Cashfree's status API subsequently returned `SUCCESS` with `COMPLETED`; the Test Environment dashboard showed Success for the matching transfer. The sandbox returned an offsetless `updated_on` value, which the adapter accepts as a provider ordering marker. An additional Submit invocation only reconciled the recorded reference. A separate database query confirmed one activated loan and a matching dashboard reference.

**Regression evidence.** Native Windows PostgreSQL initialization failed with `0xC0000005`. A disposable PostgreSQL 18.7 instance in WSL applied V10 over V9, validated all ten Flyway migrations and passed the integration test. This exercised ownership, minimum amount, uniqueness, concurrent submission claims, persistence on a new connection, pre-confirmation activation and cancellation protection, and reversal repayment protection. The backend regression passed 118 tests with 16 skipped. After the timestamp correction, all 25 focused adapter, provider settings and loan acceptance tests passed. Flutter passed 10 loan quote and application tests. The borrower dashboard suite was blocked by the Windows Dart compiler and test runner exiting before it loaded.

### CF-05B Cashfree Payouts sandbox finalization

**Security findings and controls.** The CF-05A operator role could write provider confirmation and insert loan activation rows. The disposable grant script now revokes both privileges from the approval operator. The separately authenticated worker can claim and reconcile approved rows and activate verified loans. It cannot change the amount, beneficiary, transfer reference, or create a new authorization. The borrower runtime can select only the ownership join keys and status. The operator derives exact paise from the accepted quotation and the worker independently checks the amount before submission and activation. A session advisory lock and persistent atomic claim prevent duplicate submission. An interrupted or ambiguous submission stays on its original reference even if the status lookup initially misses. A reversal keeps loan and payment history and holds repayment. Payout credentials stay in the DPAPI-backed worker process. The adapter uses the fixed sandbox host, pinned API version and no redirects. The fixture runtime, worker and operator privilege checks passed. No Cashfree SDK is installed. A live dependency advisory scan remains pending.

**Borrower API and local reconciliation.** Authenticated servicing history and loan detail return the optional `sandboxDisbursementStatus` field. Existing Loans activity and dashboard show Sandbox pending, successful, failed or reversed, and the reversed detail retains the schedule while disabling payment. Live local API checks verified the successful and reversed states for separate disposable borrowers, same-owner schedule access, cross-owner 404 and unauthenticated 401. `ReconcileAll` looks up pending, uncertain, submitting and previously confirmed references and does not invoke submission. The existing sandbox transfer remained confirmed locally. Cashfree currently rejects status calls with HTTP 403 `IP not whitelisted`; restore the sandbox egress allowlist to resume remote reconciliation. No new transfer was requested. Raw-body Payouts V2 HMAC verification passed local authenticity, tampering, malformed signature and timestamp-window tests. Public delivery still requires a registered HTTPS endpoint, the oldest active signing secret, durable event replay handling and status lookup before mutation. [Cashfree V2 webhook contract](https://www.cashfree.com/docs/api-reference/payouts/v2/webhooks/webhooks-v2)

**Migration and backup gate.** The existing WSL fixture still reported all ten successful Flyway entries and zero unvalidated payout constraints. V10 and V1–V9 migration files were preserved. The authoritative 5432 database had no payout table, and the available runtime credential cannot read `flyway_schema_history`. V10 explicitly rejects that database name. A fresh verified backup and rollback rehearsal for 5432 therefore remain pending an approved authoritative migration design and owner access. Before any separately approved application, take a restricted custom-format backup, verify its SHA-256, restore to an isolated target, and compare the source and restore Flyway history, catalog constraints, grants and table digests. Retain the archive and secure restore evidence.

**Startup and tools.** Use the CF-05A disposable fixture at `127.0.0.1:55450`. Provision `borrower_dev_runtime` and `cf05a_payout_worker` as separate password-authenticated fixture roles and apply `tools/cf05a-fixture-grants.sql`. Export the worker login as a DPAPI `PSCredential` to a private local file. Start with `./start-be08.ps1 -PayoutsSandbox -ApiOnly -Foreground -Build` and stop it with Ctrl+C in that terminal. Foreground avoids the observed Windows background process launch failure. Run `./tools/cf05a-payouts.ps1 -Action ReconcileAll -WorkerCredentialFile <private-clixml-path>` for status checks. `./start-be08.ps1 -ApiOnly` and `./start-be08.ps1 -TwilioVerify` still select synthetic and hybrid modes independently. Changes are scoped to fixture grants, operator and startup tooling, sandbox security and status code, existing Flutter servicing views and focused tests.

**Regression.** The backend regression passed 120 tests with 16 skipped. The final focused run passed 32 tests, including backend status mapping. Flutter passed all 10 targeted status and dashboard tests. The disposable WSL database verified the final privilege split, including denial of provider evidence updates and loan activation inserts to the approval operator.

### FIX-01 Synthetic borrower journey

**Root causes and fixes.** The local Android build helpers omitted the synthetic acceptance, servicing and payment defines, so ETF-025 had no document service and displayed the pricing fallback. The Android journey build now uses the existing QA defines and forwards device port 8080 to BE-08 on port 8089. BE-08 web already supplies the defines. The existing stored-quote APR, synthetic KFS and agreement, document hashes, explicit consent and verification gate remain authoritative. OTP success and session restoration now reset the stack to borrower Home. Logout and session expiry reset it to sign-in, and signed-out requests for `/home` redirect to sign-in.

**Verification.** The V9-compatible `etf_be08_rehearsal` database passed 133 HTTP checks covering registration, login, KYC, eligibility, APR and both PDFs, consent and verification rejection, submission, operator activation, successful and failed EMI resolution, balances, schedule and logout. The focused suites passed 19 backend tests and 41 Flutter tests. The JavaScript build passed, and headless Chrome verified signed-out `/home`, browser Back from authenticated Home, session restoration on reentry, and the guard after session storage was cleared. Flutter analysis reported 55 informational findings, including Flutter Material deprecations. Read-only checks confirmed the V9 payments table and absence of the V10 payout and V11 push tables in both 5432 databases. The connected POCO F4 still needs physical acceptance because the APK build hit Kotlin cross-drive cache and Windows process-launch failures.

**Startup.** From the repository root, run `.\start-be08.ps1 -Stop` before switching launcher modes. Use one rehearsal startup mode at a time.

```powershell
.\start-be08.ps1 -Rehearsal -ApiOnly -Build -Verify
# Android debug build and install with the matching certificate
.\build-install.ps1 -SyntheticJourney -DeviceSerial <device-serial>
# Web rehearsal, when port 7369 is free
.\start-be08.ps1 -Rehearsal -Build -Verify
```

For the existing QA signing certificate, build with `.\tools\android-qa-signing.ps1 -Action Build`, then run `.\build-install.ps1 -InstallOnly -SyntheticJourney -DeviceSerial <device-serial>`.

### QA-HANDOVER-01 Synthetic testing handover

**Scope and isolation.** The Windows handover uses `etf_qa_handover` on loopback PostgreSQL port 5432, runtime and operator logins dedicated to that database, and locally generated DPAPI credentials. Flyway initializes V1–V9 with the reviewed grants. Startup, queries and operator commands share the `-Handover` target. The API and web proxy use 8090 and 7370 respectively. External providers are disabled in this profile.

**Verification, 10 Dec 2026.** An empty PostgreSQL 18.7 handover database initialized through V9 and passed the privilege check. The clean-source workspace passed 133 API-only HTTP checks and 136 HTTP checks through the built Flutter web proxy. Both SQL queries ran as the handover runtime login. The PowerShell activation and both resolution commands replayed their existing outcomes on a synthetic loan. Maven passed 131 tests with 23 skipped. A read-only check confirmed `etf_borrower_dev` remains at V9. Earlier attempts encountered Windows PostgreSQL connection resets and recovery responses. Manual browser and physical-device acceptance remain separate.

**Flutter regression.** The clean-workspace run recorded 138 passes. The Firebase messaging suite lost its runner connection during loading, and Windows process-launch errors prevented a conclusive isolated rerun. Flutter analysis ran through the tool snapshot and reported 55 diagnostics.

**Publication.** The proposed private branch is `qa/synthetic-handover`. Prior backend build output and machine-specific documentation appear in local Git history, so the publication plan uses a reviewed source-only root commit. Publication awaits owner approval and authenticated confirmation of GitHub visibility and available branch name. [Local testing guide](ETF_Loans_Local_Testing_Guide.md) · [Publication plan](QA-HANDOVER-01-PUBLICATION.md)
