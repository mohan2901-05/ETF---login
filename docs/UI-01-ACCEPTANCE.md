# UI-01 borrower frontend acceptance

8–9 December 2026 · `feature/borrower-flutter-app`

**Scope.** All 35 borrower screens were reviewed in the existing Flutter application. The visual baseline is the working tree at the start of UI-01, including the earlier authentication, servicing and Firebase changes. The site map, website design specification, supplied public screenshots and BE-06/07 website screenshots informed the review. The public website could not be fetched during this run. A fixture screenshot proves how a particular state renders. Physical device behavior and live provider delivery require separate acceptance.

## Decisions and implementation

- On mobile, Welcome owns a single pair of entry actions outside its scroll view. The bar respects the side and bottom safe areas. It stacks its controls when larger text needs the width. Both actions use the existing sign-in route. On desktop they sit beneath the introduction, alongside the live EMI calculator. Its state survives resizing between layouts.
- The light theme uses the UI-01 green, paper, ink, muted and border tokens and the existing local font families. Primary actions share the themed disabled, focus, hover and pressed states. Loading keeps the button disabled, with a text alternative for reduced motion. The web host identifies English and matches the Flutter background at startup.
- Single-task borrower forms retain a bounded reading width with aligned navigation. Legal documents use a larger reading size. On compact screens, financial details stack, EMI choices wrap their monthly amount, and installment numbers sit above the date and amount. The amounts come from the original estimate, quote and servicing models.
- The sign-in form appears immediately. OTP uses the local technical face for digits, a stationary caret with reduced motion, and wrapping status messages. Web routes fade in 180 ms. Disclosure, schedule and PDF interactions honor reduced motion. The payment result pairs its existing status message with a check, error or clock icon.
- No provider, auth decision, session implementation, backend API, database setting, schema, financial formula or Android build configuration was edited by UI-01. PostgreSQL 5432, Twilio Verify, Firebase Messaging and the synthetic/hybrid mode configuration remain as found. The preview and mock services were used only for QA.

## Screen audit

Each row names the checked state and its visual evidence. Links open full-resolution local images. The compact audit uses 320 px at 150% text unless the filename or evidence description specifies another size.

| ID | Screen | Review and result | Evidence |
|---|---|---|---|
| ETF-001 | Welcome and EMI | Persistent mobile entry actions, calculator beside the desktop introduction, narrower headline at large text. Legal links, FAQ and calculator remain reachable. | [Mobile](references/UI-01/after/welcome-320.png) · [Desktop web](references/UI-01/chrome/welcome-1440.png) |
| ETF-002 | Terms | Larger reading text, capped line length and working return to Welcome. | [Terms](references/UI-01/after/audit-002.png) |
| ETF-003 | Privacy | Checked paragraph and bullet wrapping, scroll and return. | [Privacy](references/UI-01/after/audit-003.png) |
| ETF-004 | Sign in | Centered desktop form, immediate content, shared submit/loading state and accessible back button. Reviewed invalid credentials and service unavailability. | [Desktop](references/UI-01/chrome/sign-in-1440.png) · [Error](references/UI-01/after/invalid-credentials.png) |
| ETF-005 | OTP | Verified six tiles on compact width, wrapped status, local digit font, input/refocus and the full resend cooldown with system reduced motion enabled. | [OTP](references/UI-01/after/otp-320.png) |
| ETF-006 | Create account | Semantic page heading, phone field and legal links on a narrow screen. | [Create](references/UI-01/after/audit-006.png) |
| ETF-007 | Set password | Both password fields, visibility controls and save action use the existing registration flow. | [Set password](references/UI-01/after/audit-007.png) |
| ETF-008 | Forgot password | Recovery entry and legal actions fit the shared form width. | [Recovery](references/UI-01/after/audit-008.png) |
| ETF-009 | New password | Checked focused confirmation field and reachable save action with an inset keyboard. | [Keyboard simulation](references/UI-01/after/keyboard-ios-insets.png) |
| ETF-010 | Personal details | Adjusted field insets and floating labels. Full monthly take-home income label fits at 150%. | [Personal details](references/UI-01/after/audit-010.png) |
| ETF-011 | PAN | Checked consent, PAN field, header and submission action. | [PAN](references/UI-01/after/audit-011.png) |
| ETF-012 | Checking eligibility | Progress copy, indicator and available width checked. Existing retry/unavailable paths covered by tests. | [Checking](references/UI-01/after/audit-012.png) |
| ETF-013 | Eligibility result | Score, band, source and amount hierarchy use the existing assessment. | [Result](references/UI-01/after/audit-013.png) |
| ETF-014 | Update details | Identity and financial form checked at compact, mobile and desktop widths. | [Mobile](references/UI-01/after/mobile-014.png) · [Desktop](references/UI-01/after/desktop-014.png) |
| ETF-015 | Face instructions | Guidance, consent and camera action reviewed in the synthetic preview. | [Instructions](references/UI-01/after/audit-015.png) |
| ETF-016 | Live face check | Reviewed preview proportions and capture action with the synthetic camera adapter. | [Preview](references/UI-01/after/audit-016.png) |
| ETF-017 | Face result | Completion notice and return action reviewed. | [Face result](references/UI-01/after/audit-017.png) |
| ETF-018 | Verification checklist | Checked completed, failed and pending rows, action labels and retry-window information. | [Checklist](references/UI-01/after/mobile-018.png) |
| ETF-019 | Aadhaar | Larger consent text wraps and the disabled continuation action remains legible. | [Consent](references/UI-01/after/audit-019.png) |
| ETF-020 | Aadhaar result | Status, masked fixture and checklist return reviewed. | [Aadhaar result](references/UI-01/after/audit-020.png) |
| ETF-021 | Address and work | Shared form spacing and long label handling checked. | [Address](references/UI-01/after/audit-021.png) |
| ETF-022 | Bank verification | Full account confirmation label fits. Existing validation and masking covered by tests. | [Bank form](references/UI-01/after/audit-022.png) |
| ETF-023 | Choose amount and plan | Removed single-line clipping inherited from the chip. Compact options show the EMI beneath the term and remain selectable. | [Compact](references/UI-01/after/audit-023.png) · [Desktop](references/UI-01/after/desktop-023.png) |
| ETF-024 | Loan review | Reviewed aligned quoted values, disclosure summary and expandable sections. | [Review](references/UI-01/after/mobile-024.png) |
| ETF-025 | Repayment schedule | Compact schedule reflows installment, date and amount. Regular width retains three columns. | [Compact](references/UI-01/after/audit-025.png) · [Expanded](references/UI-01/after/mobile-025.png) |
| ETF-026 | KFS and agreement | Reviewed KFS expansion, agreement sheet, version, close/done controls and PDF-dialog presentation code. Preview content is synthetic. | [KFS](references/UI-01/after/mobile-026-kfs.png) · [Agreement](references/UI-01/after/mobile-026-agreement.png) |
| ETF-027 | Confirmation | Checked reference, principal, tenure, submission date and Done in the compact summary. | [Confirmation](references/UI-01/after/audit-027.png) |
| ETF-028 | Dashboard | Bounded desktop summary and navigation width, responsive column threshold and heading size. Reviewed submitted, active, pending and closed dashboard states. | [Active](references/UI-01/after/active.png) · [Pending](references/UI-01/after/pending.png) |
| ETF-029 | Loans | Checked reference empty state and route to limit. Servicing regression covers activity links. | [Empty loans](references/UI-01/after/audit-029.png) |
| ETF-030 | Active loan | Checked balances, due date and schedule. Expanded installments honor reduced motion. | [Loan detail](references/UI-01/after/schedule.png) |
| ETF-031 | Profile | Reviewed compact account detail rows, unavailable information, legal actions and sign-out presentation. | [Profile fixture](references/UI-01/after/audit-031.png) |
| ETF-032 | Notifications | Reviewed title, body, timestamp and read affordance. Tests cover pending read, failed read and empty inbox. | [Notification](references/UI-01/after/audit-032.png) |
| ETF-033 | Delete account | Checked confirmation input and disabled submit. Tests retain explicit confirmation and cancellation. | [Deletion](references/UI-01/after/audit-033.png) |
| ETF-034 | Pay EMI | Checked installment amounts, synthetic outcome selector and disabled action before selection. Tests cover uncertainty and reuse of the same request key. | [Pay EMI](references/UI-01/after/pay-emi.png) |
| ETF-035 | Payment result | Distinct visible and textual success, failure and pending states. Refresh remains available for a pending payment. | [Paid](references/UI-01/after/audit-035-succeeded.png) · [Failed](references/UI-01/after/audit-035-failed.png) · [Pending](references/UI-01/after/payment-result.png) |

## Files changed by UI-01

Paths below are relative to `etf-loans-flutter/` unless indicated. Several files already contained in-progress work when UI-01 began.

| Area | Files |
|---|---|
| Theme, controls and values | `lib/theme/theme_config.dart`, `lib/shared/widgets/custom_widgets.dart`, `borrower_detail_row.dart` and `emi_calculator.dart` in the same widgets directory |
| Public and legal | `lib/features/welcome/welcome_screen.dart`, `lib/features/legal/legal_document.dart`, `web/index.html` |
| Authentication and account presentation | `lib/features/authentication/screens/` — `login_screen.dart`, `otp_verification_screen.dart`, `account_access_screen.dart`, `borrower_dashboard.dart`, `borrower_account_tabs.dart`, `borrower_payment_pages.dart` |
| Forms and loan review | `lib/features/onboarding/borrower_form_widgets.dart`, `lib/features/loan_application/` — `loan_selection_screen.dart`, `loan_review_screen.dart`, `loan_pdf_file_web.dart` |
| Automated regression | `test/welcome_screen_test.dart`, `test/otp_verification_screen_test.dart`, `test/phase05_loan_application_test.dart` |
| Repository documentation | `docs/UI-01-ACCEPTANCE.md`, `docs/ETF_Loans_Master_Plan.md` |

## Captures and acceptance boundaries

The [before](references/UI-01/before) and [after](references/UI-01/after) directories contain Flutter widget renders. Matching filenames identify the same viewport and scenario. The [Chrome directory](references/UI-01/chrome) contains captures of the compiled web app. The reference directory is ignored by Git in this repository. Images remain available in this workspace.

The 29 baseline renders include Welcome at 320, 390, 768, 844 landscape and 1440 px, plus sign-in errors, OTP, verification, loan selection, review, disclosures, dashboards and payment. The compact and landscape Welcome renders use 150% text. Isolated widget frames can precede logo decoding. The Chrome captures show the packaged assets. The synthetic preview banner and debug ribbon belong to the QA fixture.

## Verification results

| Check | Measured result |
|---|---|
| Default regression | **130 passed, 0 failed** on 9 December in the existing single-worker harness importing all suite entry points. The earlier file-by-file run lost two Windows workers before loading. The affected legal and EMI suites passed individually. |
| Focused continuation checks | **12 passed, 0 failed** across Welcome and OTP. Verified Android and iOS haptic dispatch with Flutter platform variants, disabled input while loading, the static reduced-motion progress label and a ten-second resend cooldown with reduced motion enabled. |
| Feature-enabled dashboard payment | **1 passed** with synthetic acceptance, servicing and payments enabled. The test opens the payable EMI from Home and checks the dashboard refreshes on return. The default regression also exercises payment status, retry keys, account deletion and notification handling with injected fixtures. |
| Initial all-flags run | **114 passed, 7 assertion failures, 1 suite-load disconnect.** Payment preload consumed the schedule fixture’s first detail failure. Enabled servicing superseded the acceptance-only Loans fixtures in two tests, prevented a dashboard-limit fixture from loading correctly and blocked two eligibility routing tests without a no-exposure servicing response. The production success test inherited synthetic flags and correctly rejected that configuration. |
| Analysis | **0 errors, 0 warnings, 54 informational diagnostics**, all for the existing Material import deprecation on this Flutter SDK. Final run used `flutter analyze --no-pub --no-fatal-infos`. |
| Flutter web | The final debug bundle built and opened sign-in from Welcome in headless Chrome on 9 December. Existing Chrome captures cover **320, 360, 390, 430, 600, 768, 844 landscape, 1024, 1280, 1440 and 1920 px**, with sign-in at 390 and 1440 px. |
| Safe area, keyboard and text | Widget tests exercised both entry actions before and after scrolling, a 34 px bottom inset in portrait and landscape, Tab traversal and Enter activation. The suite also covers 150% and 200% text, password fields with keyboard insets, restored legal scroll position, calculator state after resizing and the compact EMI option. |
| Visual review | **29 before, 60 after and 13 Chrome captures**. Reviewed all 35 screen IDs. The review caught a clipped rate, long input labels, a broken headline word and cramped schedule columns at 320 px. Recaptures show the corrected layouts. [Before contact sheet](references/UI-01/before.png) · [After contact sheet](references/UI-01/after.png) · [Chrome contact sheet](references/UI-01/chrome.png) |
| Hallmark | The static web host sweep finished with 0 FAIL, 0 REFLEX and 0 WARN. Its Puppeteer render tier was unavailable. Visual review used the actual Chrome renderer and Flutter capture harness. The HTML lint does not inspect Flutter's canvas widgets. |

Test logs and temporary capture harnesses are in `etf-loans-flutter/build/ui01/`. The standard regression includes authentication purpose boundaries, session handling, EMI calculations, consent, loan acceptance, verification, account operations, deployment guards and FCM adapter tests. Live Twilio and Firebase checks were outside this frontend run.

The 9 December continuation reused the existing layout captures after reviewing Welcome landscape, tablet and compact OTP. The changes affect native feedback, loading motion and elapsed-time behavior. Targeted tests supply evidence for those interactions. See `resume-regression.log` and `resume-analyze.log` for the final runs.

## UI-01-QA fixture corrections

The dashboard tests now distinguish payment preload from schedule retry and assert that servicing history takes precedence over the acceptance-only receipt lookup. Eligibility routing uses an authenticated no-exposure servicing fixture when the flag is active. Deployment tests set explicit flag values for hosted checks and exercise all three synthetic flags together for Android debug and loopback web. Production still rejects each flag independently.

Changes are confined to `borrower_dashboard_test.dart`, `phase04_eligibility_test.dart`, `deployment_configuration_test.dart` and `support/servicing_fixture.dart` under `etf-loans-flutter/test/`, plus this report and the master tracker.

**Local UI acceptance closed.** The supported local QA configuration uses `SYNTHETIC_LOAN_ACCEPTANCE=true`, `SYNTHETIC_LOAN_SERVICING=true` and `SYNTHETIC_PAYMENTS=true`. The consolidated single-worker run passed **131 tests, zero failures**. Focused tests passed across dashboard, eligibility, deployment, loan acceptance and payment (**34 total** across the affected suite runs). The interrupted onboarding suite passed **7 of 7** on its standalone retry and also passed in the consolidated run. The original Windows worker closed its connection before the suite loaded. The cause was unrecorded and the retry did not reproduce it.

The affected suites also passed **21 tests** with default flags. Verification logs under `etf-loans-flutter/build/ui01/` include `qa-consolidated.log`, `qa-eligibility-onboarding.log` and `qa-default-focused.log`. These are fixture-backed checks of Flutter feature configuration. Physical device and live provider acceptance remain pending.

## Remaining manual acceptance

- Physical Android and iOS checks for haptic feel, system navigation and home indicators, real keyboards/autofill, screen readers, native camera/verifications, PDF opening and return from background. ADB reported no connected Android device. The iOS checks here use a simulated Flutter platform, 34 px bottom safe area and a separate 300 px keyboard inset.
- Safari/WebKit and Firefox rendering, native browser assistive technology and live device delivery of SMS or push. No provider credentials, live SMS, Firebase messages or money movements were used for UI-01.

