# Windows local development

Use PowerShell 5.1 from the repository root. The scripts honor the machine's execution policies. If a trusted script is blocked because Windows marked it as downloaded, review it and use `Unblock-File -LiteralPath .\script-name.ps1` on that file. Leave the current execution policy in place.

## One-time setup

- Keep JDK 17 available through `JAVA_HOME` for Spring Boot and Maven. GitHub Actions provisions its own pinned JDK for APK builds.
- Put Flutter's `bin`, Maven's `bin` and the Android SDK's `platform-tools` on the Windows user PATH once. Set `ANDROID_HOME` to the installed SDK. Restart Antigravity after environment changes.
- Copy the existing DPAPI-encrypted `device.local.clixml` into the ignored `.local-dev\` directory. It can be decrypted by the Windows account and computer that created it. Use `-Credentials` for an alternative file. Keep its target on loopback and use the pre-provisioned synthetic-only `etf_loans_device` database.
- Enable USB debugging on the phone and approve this computer. If several physical devices are online, pass `-DeviceSerial`.
- Check that the existing PostgreSQL Windows service is running. If this installation's `postgresql-x64-18` service is stopped, run `Start-Service postgresql-x64-18` from an elevated PowerShell.

## Daily commands

From the repository root in the first PowerShell terminal, start the isolated backend.

```powershell
.\start-local-dev.ps1 -SkipPhone
```

For Chrome visual acceptance, build the normal Flutter entry point and serve its complete bundle. Rebuild after Flutter source changes.

```powershell
Push-Location .\etf-loans-flutter
cmd /d /c 'flutter build web --no-pub --no-web-resources-cdn --no-wasm-dry-run --pwa-strategy=none --dart-define=API_BASE_URL=http://127.0.0.1:7360'
Pop-Location
node .\serve-local-web.mjs
```

Open `http://127.0.0.1:7360` in a fresh Chrome profile or clear site data for that origin once if it previously served a service-worker build. The server validates the asset manifest, logo, SVG and fonts before binding, serves the bundle with `Cache-Control: no-store`, and forwards `/api/` to port 8080 only when the workspace backend reports local synthetic mode. Restart through the backend launcher after updating an older checkout. If the Flutter batch launcher fails, invoke the cached tool from `etf-loans-flutter`.

```powershell
$flutter = '<Flutter SDK directory>'
$env:FLUTTER_ROOT = $flutter
& "$flutter\bin\cache\dart-sdk\bin\dart.exe" `
  "--packages=$flutter\packages\flutter_tools\.dart_tool\package_config.json" `
  "$flutter\packages\flutter_tools\bin\flutter_tools.dart" `
  --no-version-check build web --no-pub --no-web-resources-cdn --no-wasm-dry-run `
  --pwa-strategy=none --dart-define=API_BASE_URL=http://127.0.0.1:7360
```

The backend launcher supplies mock OTP, synthetic PAN and the `financial-fixture` eligibility scenario on each fresh start. These work in a new terminal using the existing encrypted configuration. A matching healthy process is reused. A tracked Java process started by the old launcher or with a different fixture is restarted. Pass `-EligibilityScenario` with `eligible`, `ineligible` or `failure` to switch fixtures. Keep the displayed mock OTP in your local terminal.

Start waits for health on port 8080 and generates a synthetic OTP for that backend session. The default cooldown is 10 seconds, startup Flyway is disabled, and Hibernate validates the installed schema. If PostgreSQL enters recovery and Java exits, the launcher waits for PostgreSQL and retries within the startup timeout. After a backend restart, request a new OTP challenge and use the code from that launch.

The launcher packages the backend from the local Maven cache when main sources or the POM change, then starts the executable JAR directly with Java. Packaging diagnostics are in `.local-dev\backend-build.log`. For startup failures, inspect `.local-dev\backend.out.log` and `.local-dev\backend.err.log`.

Run `.\stop-local-dev.ps1` from the repository root to stop the tracked backend. The script checks the recorded workspace, executable, process ID and creation time. If a different process owns port 8080, identify it independently.

The workspace also supplies VS Code-format tasks under `.vscode/tasks.json`. Use them if Antigravity exposes **Tasks: Run Task**. The PowerShell commands work independently of the IDE.

## Android APK build and device setup

Use the **ETF Loans QA ARM64 debug APK** workflow on Ubuntu for signed QA builds. It publishes `ETF-Loans-QA-arm64-debug` with the APK, SHA-256 checksum and build metadata. See [QA Android signing](#qa-android-signing) for setup and dispatch. QA-04 and BE-05 retain their archived artifacts. [Workflow](../.github/workflows/qa-04c-arm64-debug.yml) · [Accepted BE-04 run](https://github.com/mohan2901-05/ETF---login/actions/runs/45992861254)

The workflow uses the committed lockfile and pins Flutter 3.50.1, Temurin 17.0.19+10, AGP 9.1.1, Gradle 9.3.1, and NDK 28.2.13676358. It opts in to ARM64 filtering for the app and JNI modules and builds the normal borrower entry point with `API_BASE_URL=http://127.0.0.1:8080`. Its debug manifest enables HTTP to that loopback address.

From the repository root, start the local backend with the phone connected. The launcher restores ADB reverse automatically. If the USB connection is interrupted, restore and verify the mapping explicitly.

```powershell
.\start-local-dev.ps1 -DeviceSerial <device-serial>
adb -s <device-serial> reverse tcp:8080 tcp:8080
adb -s <device-serial> reverse --list
```

The device connects to its own `127.0.0.1:8080`. For BE-05 acceptance, start QA-05A and point the device at its backend with `adb -s <device-serial> reverse tcp:8080 tcp:8085`. After extracting the intended artifact, compare its SHA-256 with the supplied checksum. Transfer the current BE-05 APK with `adb -s <device-serial> push .\ETF-Loans-BE05.apk /sdcard/Download/ETF-Loans-BE05.apk` and open it from Downloads.

APK updates require the installed app and the replacement to use the same signing certificate. CI and Windows debug keystores can produce different certificates for the same app ID, which triggers an Android signing conflict. Use a build signed with the installed certificate to preserve app data during an upgrade. A fresh installation after removing the old app clears its local data and session. Consistent development signing across CI and Windows remains pending.

Windows APK attempts reached Flutter child-process launch failures, JNI CMake/Ninja access violations and a stalled Flutter launcher. Local diagnostic paths include `.local-dev\apk-build.log` and `.local-dev\apk-build-first-attempt.log`. Prefer the CI artifact after these failures.

## Borrower profile and PAN

Use the isolated development database provisioned through V5 for BE-04. Its Flyway history records V1 and V2 as a V2 baseline, followed by V3, V4 and V5. Keep the existing provisioned database across daily starts.

The original V5 provisioning procedure established a V2 baseline on the loopback demo database and targeted V5 with both Flyway locations. Use `qa05a.ps1 -Action Setup` for a fresh V6 acceptance database.

The isolated runtime role needs `SELECT`, `INSERT`, and `UPDATE` on `public.borrower_profiles`. Have the migration owner apply those table-level grants after approval.

To test the profile flow, use **Synthetic Borrower**, **13/02/1990**, **`ZZZZZ0000Z`**, and check PAN consent. The synthetic adapter accepts that PAN only. A successful save leads to a separate credit assessment consent screen.

## Eligibility in Chrome

For new isolated databases, run the PostgreSQL verification suite before provisioning V4 with both Flyway locations as migration owner. The runtime role needs SELECT and INSERT on `eligibility_assessments` and UPDATE on its mutable lifecycle and result columns. Existing profile grants cover the revision column.

The `eligible` scenario always returns the same sample values. A financial change still creates an assessment with a new offer reference. The development-only `financial-fixture` scenario accepts any valid nonnegative income and EMI with up to two decimal places. Use a fresh synthetic profile when switching scenarios because a result for an unchanged revision is reusable until expiry.

The fixture calculates gross monthly capacity as one third of income above ₹12,000, rounded down to paise, with a minimum of zero. It subtracts existing EMI. A positive remainder is the sample affordable EMI, and the sample limit is ten times that remainder plus ₹10,000. A zero or negative remainder is ineligible. These amounts are synthetic and have no production lending use.

| Monthly income | Other monthly EMIs | Expected result |
| --- | --- | --- |
| ₹42,000 | ₹1,000 | ₹1,00,000 limit and ₹9,000 affordable monthly EMI |
| ₹48,000 | ₹1,000 | ₹1,20,000 limit and ₹11,000 affordable monthly EMI |
| ₹48,000 | ₹5,000 | ₹80,000 limit and ₹7,000 affordable monthly EMI |
| ₹48,000 | ₹12,000 | Ineligible |
| ₹60,000 | ₹10,000 | ₹70,000 limit and ₹6,000 affordable monthly EMI |

Invalid profile inputs return HTTP 400. New assessment failures distinguish provider errors (502), service unavailability (503), and provider timeout (504). Stale or expired assessments still return 410. The `ineligible` and `failure` scenarios remain available for standalone checks.

1. Restart Flutter with the Chrome command above so both tabs load the current app. Assess the first input pair in tab A. Confirm **Check eligibility** stays disabled until you give separate credit assessment consent.
2. In tab B for the same borrower, update income to ₹48,000, save, and consent again. Confirm the second offer amounts. In tab A, select **Choose loan amount** on the previous result. Expect a fresh GET returning HTTP 410, the reassessment prompt and ETF-023 to stay closed.
3. Give fresh consent in tab A and open ETF-023 from the current offer. Loan options remain unavailable. In tab B change only EMIs to ₹5,000, save, and consent. Confirm the third offer amounts. Return to tab A and expect it to close ETF-023 after another HTTP 410, with the reassessment prompt ready.

For the BE-03C regression, start with the standard launcher, then save income **60000** and EMI **10000** in ETF-014. Give fresh credit consent and confirm the ₹70,000 sample limit and ₹6,000 affordable EMI. Recheck without changing finances to confirm reuse. Change those finances in a second tab to confirm the first tab's previous offer is stale.

BE-03C verification passed nine input pairs against the device PostgreSQL backend after a cold restart. Normal Chrome at port 7357 confirmed the ₹60,000/₹10,000 result, same-revision reuse, and HTTP 410 on both stale offer click and tab resume. Flyway history remained at V4.

## Loan quotations in Chrome

Run `verify-phase02-backend.ps1` with the installed Maven command. Its PostgreSQL run exercises the V4-to-V5 upgrade, quote options, ownership, pricing, affordability, concurrent retries, expiry and financial revision changes. Its H2 run skips PostgreSQL-only tests.

The accepted V5 demo uses `start-local-dev.ps1 -SkipPhone` and the daily Chrome workflow on port 7360. Use the separate QA-05A cluster for V6 acceptance.

With the synthetic ₹42,000 income and ₹1,000 EMI fixture, complete eligibility and choose ₹10,000 for six months. Check that review shows ₹1,200 interest, ₹11,200 repayment, five payments of ₹1,866 and a final payment of ₹1,870. Open the schedule, then return to selection and confirm the term stays selected. Save changed finances in a second tab and verify the prior quote shows a stale notice when reopened or on tab resume. The agreement, Key Facts Statement and final acceptance remain gated.

For Flutter regressions, run `flutter test --no-pub --concurrency=1 test/api_loan_quote_service_test.dart test/phase05_loan_application_test.dart` from `etf-loans-flutter`.

## QA-05A isolated BE-05 acceptance

QA-05A uses workspace PostgreSQL on loopback port `55435`, Java on `8085`, and a web bundle and API proxy on `7365`. The database is named `etf_loans_device` inside the separate cluster to satisfy the local profile guard. The cluster uses DPAPI-protected credentials and separate owner and runtime logins.

For a fresh workspace, package the backend copy and provision V6 from the repository root with JDK 17 and Maven on PATH.

```powershell
$qaBackend = New-Item -ItemType Directory -Force .local-dev/qa05a/backend
Copy-Item etf-loans-backend/pom.xml $qaBackend.FullName
Copy-Item etf-loans-backend/src $qaBackend.FullName -Recurse -Force
Push-Location $qaBackend.FullName
cmd /d /c 'mvn -o -B -Daether.syncContext.named.factory=noop -Dmaven.test.skip=true package'
Pop-Location
.\qa05a.ps1 -Action Setup
```

Setup applies V1–V5 as owner, seeds a synthetic borrower, assessment and quote, compares the V5 records before and after V6, and verifies runtime grants. Hibernate validates the installed schema. Runtime grants cover required reads, inserts and column updates. Schema creation and migration history writes require the owner.

The existing `.dart_tool/be05-app` bundle targets port `7360`. Build the QA bundle once for port `7365`, then reuse it until the app source or port changes.

```powershell
Push-Location etf-loans-flutter
cmd /d /c 'flutter build web --no-pub --no-web-resources-cdn --no-wasm-dry-run --pwa-strategy=none --no-tree-shake-icons --output=.dart_tool/qa05a-web --dart-define=API_BASE_URL=http://127.0.0.1:7365'
Pop-Location
.\qa05a.ps1 -Action Start -VerificationScenario pass
node tools/qa05a-smoke.mjs
# Stop the acceptance services when finished.
.\qa05a.ps1 -Action Stop
```

Open `http://127.0.0.1:7365` in Chrome. Register a fresh synthetic mobile number. Use mock OTP `123456`, PAN `ZZZZZ0000Z`, INR 42,000 monthly income and INR 1,000 external EMI. The bank form displays its fixture. The smoke test creates its own synthetic account, checks the dashboard APIs and all five checklist statuses, and persists a six-month INR 10,000 quote. Browser camera and Android acceptance use the interactive UI. Logs are under `.local-dev/qa05a`.

QA-05A verified the owner migration and scoped grants, all 45 previously interrupted PostgreSQL cases across targeted reruns, and 28 HTTP checks through the direct backend and proxy. Chrome loaded the isolated bundle, and the user reported passing BE-05 manual Chrome functionality.

QA-05F closed BE-05 for local synthetic verification on 2 December 2026. The user confirmed that physical retesting of commit `40a4d2d` finished on POCO F4 `<device-serial>`. The user supplied no per-check outcomes or updated total. The signed APK was transferred to `/sdcard/Download/ETF-Loans-BE05E.apk`, and its SHA-256 and ADB connection from `8080` to QA backend `8085` were verified. [Actions run](https://github.com/mohan2901-05/ETF---login/actions/runs/46822445548) · [APK artifact](https://github.com/mohan2901-05/ETF---login/actions/runs/46822445548/artifacts/15576133013)

Use the V5 demo and V6 acceptance launchers with their respective databases and ports. Pending technical debt includes consistent QA signing, approved production OTP, PAN, credit eligibility, face identity verification, hosted DigiLocker, bank verification, and production pricing/APR. The QA-05E signing certificate differed from the installed build. A dedicated QA signing key managed outside Git requires approval. BE-06 starts with approved versioned disclosures and a server-side acceptance contract for current quotes, verification evidence, and consent.

## QA-02 functional inventory at that checkpoint

The normal app and the debug preview have separate entry points. To open the debug preview, use the Chrome launch command with `--web-port=7358 -t tool/borrower_preview.dart`. The preview uses in-memory fixtures and does not connect to the backend.

| Screens | Normal app | Debug preview |
| --- | --- | --- |
| ETF-010, ETF-014 | Integrated borrower profile creation, retrieval and financial updates in PostgreSQL. | Synthetic form flows with simulated saves. |
| ETF-011–013 | Integrated PAN and eligibility APIs with synthetic local providers. Separate consent, polling and reassessment are connected. | Synthetic PAN, simulated assessment states and sample results. The sample result has no server-issued offer. |
| ETF-015–018 | UI for face instructions, capture/result states and checklist. Camera adapter, face provider and offer-scoped verification backend remain unimplemented. | Synthetic face session and checklist. No real camera capture. |
| ETF-019–022 | UI for Aadhaar, address/work and bank verification. DigiLocker handoff, persisted submissions and bank verification remain unimplemented. | Synthetic Aadhaar results and submit states for the forms. |
| ETF-023 | Integrated handoff with server offer revalidation. Loan options remain unavailable pending BE-04. | Synthetic amount and term options. |
| ETF-024–026 | UI for quote review, schedule, agreement and Key Facts Statement. Authoritative data, final acceptance and document downloads remain unimplemented. | Synthetic quote, schedule and disclosures. |

The broken daily startup was traced to PAN and eligibility provider settings that lived only in the prior terminal. After the fix, authenticated API smoke checks passed for registration, login, recovery, session revocation and login with the new password, profile creation/retrieval/update, PAN, eligibility reassessment and stale-offer HTTP 410. Normal Chrome on 7357 loaded and saved a profile through backend port 8080, checked eligibility and opened ETF-023. Chrome opened all 18 preview entries, including both ETF-026 viewers, without borrower API requests. The device database retained its V2 baseline, V3/V4 history, scoped runtime privileges and prior assessment rows.

## QA-03 integrated Chrome acceptance

- Restart Flutter to pick up source changes, use the normal entry point, and keep the same loopback origin when refreshing. Browser secure storage is scoped to its origin.
- Use a fresh, unused ten-digit synthetic mobile number starting with 6–9 and a password of at least 12 characters and at most 72 UTF-8 bytes. Use the current development OTP. After registration or password recovery saves the password, sign in explicitly. These flows do not issue a bearer session.
- For a new borrower use **Synthetic Borrower**, **13/02/1990**, **Salaried**, income **42000**, EMI **1000**, PAN **`ZZZZZ0000Z`**, and give PAN consent. Give separate credit assessment consent after the profile save. The BE-03C formula above extends the original fixture pairs.
- Use a separate verified borrower for ETF-014. The full date of birth is read-only. **Save and recheck eligibility** saves finances and opens credit assessment consent. For the two-tab stale-offer checks, change the pair to **48000/1000** and then **48000/5000**. ETF-023 opens for a current offer. Loan options remain unavailable.

The original Chrome build kept sign-in visible when refreshing `/#/login` even though token validation returned HTTP 200. The corrected route restores the verified session. Normal Chrome passed registration, mouse-focused OTP entry, password setup, sign-in, refresh, recovery, PAN and credit consent, and ETF-023 handoff on a fresh account. A separate verified account passed ETF-014 reassessment and returned HTTP 410 for stale offers on both click and tab resume. Validate the launcher's recovery retry, retry ceiling and fail-fast behavior with `.\verify-local-startup.ps1`.

PostgreSQL confirmed revisions 0, 1 and 2 with assessment and offer prefixes `6891b6db/ac5356ce`, `14b6054d/699ec1e3` and `7afe9e60/6353d7d8`. A standard cold start and a new authenticated assessment passed with the default providers. Dart analysis and the three launcher regressions passed. The Flutter widget runner was blocked by Windows access to Android Studio's Java executable before tests started.

## Verification status

DEV-01 and DEV-01A backend automation passed live verification. Two start/stop cycles reached HTTP health, a repeated start reused the tracked Java process, and both scripts refused an unrelated port listener. Hibernate validated the schema with startup Flyway disabled.

DEV-01B's CMD quoting fix passed the Flutter compile task on the diagnostic run. Later Windows attempts still encountered an access violation (`0xC0000005`) or a stalled launcher.

QA-04 closed the implemented BE-01 through BE-04A scope. GitHub Actions built and verified the ARM64 debug APK from commit `f3a7eba` in run `45992861254`. The transferred APK matched its SHA-256 on POCO F4 serial `<device-serial>`. The user reported successful installation and **15 of 15** manual acceptance checks at that checkpoint. [Acceptance record](ETF_Loans_Master_Plan.md#21-qa-04-physical-android-acceptance)
### BE-08 borrower payments

Run from the repository root under the Windows account that owns the protected credentials. The persistent and rehearsal databases use the PostgreSQL 18 Windows service at `127.0.0.1:5432`. The launcher validates the scoped runtime login before starting Java on 8089 and the optional web proxy on 7369. Runtime Flyway stays disabled. The older QA-05A, QA-06A and QA-07A procedures target their historical fixtures.

| Operation | Command |
| --- | --- |
| Build and start the disposable app with lifecycle and Chrome checks | `./start-be08.ps1 -Rehearsal -Build -Verify -Chrome` |
| Run authenticated lifecycle checks against the disposable API | `./start-be08.ps1 -Rehearsal -ApiOnly -Verify` |
| Stop tracked BE-08 Java and web processes before changing targets | `./start-be08.ps1 -Stop` |
| Start the migrated persistent app | `./start-be08.ps1` |
| Start the migrated API for Android QA | `./start-be08.ps1 -ApiOnly` |
| Resolve a disposable pending payment | `./tools/be08-db.ps1 -Action Resolve -Rehearsal -Borrower <uuid> -Payment <uuid> -Outcome succeeded` |

Check `Get-Service postgresql-x64-18` if the database preflight fails. API startup diagnostics are in `.local-dev/be08/backend.{out,err}.log`.

The rehearsal starts from the protected V8 baseline and uses fresh synthetic borrower and foreign-account fixtures. Its accepted six-month ₹50,000 quote has a ₹9,335 final installment. The API suite covers replay, provider simulation, concurrent settlement, concurrent new application, and a deletion request competing with reservation creation. Promotion requires the verified backup, unchanged V8 records, reviewed SQL hashes and a successful authenticated rehearsal.

BE-08 passed 131 rehearsal HTTP checks. Persistent V9 was applied as owner and validated against the protected V8 backup on 3 December 2026. The archived V8 upgrade commands require `-LegacySource`. The 5432 databases already contain V9 and its grants.

Ten focused Flutter tests passed across the inbox, dashboard and payment-page runs. The JavaScript bundle built successfully and the rehearsal proxy served it. Chrome loaded the authenticated app, but the full capture run remains open after Windows interrupted the operator process.

Activate a synthetic submission with `./tools/be08-db.ps1 -Action Activate -Borrower <uuid> -Application <uuid>`. Use `Cancel` with the same arguments for a still-submitted application. Add `-Rehearsal` to target the disposable restore. The payment resolve command supports `succeeded` and `failed`.

### QA-08C maintenance

Use the scoped DPAPI runtime and operator credentials for the consolidated databases.

```powershell
./tools/qa08c-credentials.ps1 -Action Health
```

The Windows PostgreSQL service administrator manages ownership and credential rotation on 5432. The non-login `borrower_dev_owner` retains database and object ownership. The historical rotation and single-user recovery commands require `-LegacySource` and target the old source cluster. Coordinate any rotation with the database administrator so both DPAPI consumers and the rollback credentials stay usable.

Retrieve a credential as a local `PSCredential` object or open an authenticated psql shell without displaying the password.

```powershell
$credential = ./tools/qa08c-credentials.ps1 -Action Get -Role operator
./tools/qa08c-credentials.ps1 -Action Connect -Role operator
```

Choose `runtime` or `operator` for either command on 5432.

On 3 December 2026, the two reported EMIs both recorded immediate success. Each settled ₹5,000 principal and ₹600 interest, leaving ₹20,000 principal and ₹22,400 repayment outstanding across four EMIs. The payment form requires an explicit synthetic outcome. The PostgreSQL log shows Windows backend access violations (`0xC0000005`) and subprocess creation errors followed by automatic WAL recovery. The launcher uses synchronous I/O, 32 MB shared buffers, and a small reusable loopback connection pool. The exact faulting native module remains unverified.

QA-08C verified the rotated runtime and operator credentials and admin-to-owner assumption. The disposable lifecycle passed 131 HTTP checks with the new credentials, including activation, pending resolution, unchanged balances for pending and failed attempts, and exactly-once settlement. Four focused Flutter payment tests passed.

## QA Android signing

The QA certificate is pinned in [qa-signing.sha256](../etf-loans-flutter/android/qa-signing.sha256). The RSA key lives in the PKCS#12 file `%LOCALAPPDATA%\ETF-Loans-Android-QA\borrower-qa.p12` under alias `etf-loans-qa`. Its shared store and key password is DPAPI-protected for the current Windows user in `signing-password.clixml` beside the keystore. The folder is restricted to that user. Back up the PKCS#12 and its password in organization-approved protected storage. A DPAPI file alone cannot recover the password on a different account or machine.

The signing helper uses Windows PowerShell 5.1 and JDK 17's `keytool.exe`. From the repository root, run `./tools/android-qa-signing.ps1 -Action Verify` to check ACLs, the private-key entry and the pinned public fingerprint. Run `-Action Report` with the local Android toolchain and cached dependencies to inspect the Gradle signing variants without building. After build approval, `-Action Build` builds the local ARM64 debug APK. QA signing is opt-in and applies only to debug. Production signing remains a separate configuration.

### GitHub Actions setup

1. In **Settings → Environments**, create `android-qa` and restrict deployment branches to `feature/borrower-flutter-app`.
2. With a GitHub CLI session authorized to manage this repository's environment secrets, run `./tools/android-qa-signing.ps1 -Action SetGitHubSecrets` on the key-owning machine. It sends `ETF_QA_STORE_PASSWORD` and `ETF_QA_KEYSTORE_BASE64` directly through stdin. The latter is the Base64 encoding of the entire PKCS#12 file. The alias and SHA-256 certificate fingerprint are public configuration. [GitHub CLI secret setup](https://cli.github.com/manual/gh_secret_set)
3. When an APK build is authorized, use the workflow's **Run workflow** action on `feature/borrower-flutter-app` if the workflow is present on the default branch. While it exists only on the feature branch, include `[qa-apk]` in the head commit message of an approved push to that branch. A routine checkpoint push skips the build. [Workflow event requirements](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_dispatch)

### Install or update the QA APK

Extract `ETF-Loans-QA-arm64-debug`. Compare `Get-FileHash ./ETF-Loans-QA.apk -Algorithm SHA256` with the artifact checksum. Run Android Build Tools' `apksigner verify --print-certs ./ETF-Loans-QA.apk` and compare its signer SHA-256 with the pinned fingerprint. Use the same package ID `com.example.etf_loans`, certificate, and an equal or higher version code for future updates. [Android APK signing verification](https://developer.android.com/tools/apksigner)

On POCO F4 `<device-serial>`, an existing APK signed with an earlier debug certificate requires a one-time uninstall. This clears the app's local data and session. After confirming the device is ready, run `adb -s <device-serial> uninstall com.example.etf_loans`, then install the QA APK with `adb -s <device-serial> install ./ETF-Loans-QA.apk`. If the installed package already uses the pinned certificate, update in place with `adb -s <device-serial> install -r ./ETF-Loans-QA.apk`.

For BE-08 device QA, start the approved backend with `./start-be08.ps1 -ApiOnly` and map the APK's loopback endpoint with `adb -s <device-serial> reverse tcp:8080 tcp:8089`. Use `./start-be08.ps1` to test Chrome against the same backend. The Android QA artifact's build metadata records that synthetic acceptance, servicing and payments are enabled and Flutter mock authentication is disabled.

## INT-01D local provider modes

Use regular Windows PowerShell under the account that owns the database and provider credential files. Run from the repository root. Setup prompts for the Account SID, API Key SID, API Key Secret, Verify Service SID and the trial-verified Indian mobile in `+91` E.164 format. It accepts a Verify service without a sender number. The helper stores the values with user-scoped Windows DPAPI and checks the private ACLs.

```powershell
powershell.exe -NoProfile -File .\tools\provider-credentials.ps1 -Action Setup -Product Twilio
powershell.exe -NoProfile -File .\tools\provider-credentials.ps1 -Action Check -Product Twilio
.\start-be08.ps1 -Stop
.\start-be08.ps1 -TwilioVerify
Invoke-RestMethod http://127.0.0.1:8089/api/health
```

Use `.\start-be08.ps1` for the fully synthetic app, or add `-ApiOnly` for its API. Use `-TwilioVerify` for the hybrid API. Both target `etf_borrower_dev:5432` and enable synthetic PAN, Aadhaar, bank and face verification, eligibility and credit scoring, pricing, servicing and payments. Hybrid mode selects Twilio for OTP and disables mock OTP. Use `-Build` after changing the source. Stop the running launcher before switching modes. The health response reports `local-synthetic` or `local-hybrid` after it checks database connectivity.

The Twilio launcher passes DPAPI credentials to Java through the process environment and restores the calling environment. Run Flutter in a separate terminal for the hybrid API.

```powershell
Set-Location .\etf-loans-flutter
cmd /d /c flutter run -d web-server --no-pub --web-hostname=127.0.0.1 --web-port=7369 --dart-define=API_BASE_URL=http://127.0.0.1:8089 --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true --dart-define=SYNTHETIC_LOAN_SERVICING=true --dart-define=SYNTHETIC_PAYMENTS=true
```

Open `http://127.0.0.1:7369` in Chrome. On a password-enabled account, choose **Sign in** or **Forgot password**. **Create account** enrolls a new number or an active account without a password. Its generic code request protects account privacy. Enter the code directly in the app, then confirm that **Check eligibility** returns an assessment for a borrower profile with the required details. Report outcomes without sharing the mobile, password, OTP or bearer token.

## DB-01 consolidation and rollback

The BE-08 source at `.local-dev/persistent-dev/postgres` contained `etf_borrower_dev` and the disposable `etf_be08_rehearsal`. Both were restored as separate staging databases on the Windows service, compared to their sources, then promoted under their original names. The earlier application, device and Phase 02 databases on 5432 remain separate.

The historical QA-05A, QA-06A and QA-07A databases were restored and compared on 5432 as `etf_archive_qa05a`, `etf_archive_qa06a` and `etf_archive_qa07a`. The archive names distinguish them from active databases, including the existing `etf_loans_device`. Their owner and grant identities are preserved with logins disabled. The original checkpoint clusters are stopped and retained.

Older BE-03, BE-05 and BE-09 scratch test clusters remain offline in the workspace. Their repeatable test fixtures stay outside the borrower and QA checkpoint databases.

The protected logical archives and SHA-256 manifest are in `.local-dev/persistent-dev/backups/db01-20261208/`. The source role archive is sensitive and stays in that ACL-restricted directory. Restore to staging with `pg_restore --exit-on-error --single-transaction` after the database administrator prepares the database owner, locale, scoped roles and database grants. [PostgreSQL logical backup documentation](https://www.postgresql.org/docs/18/backup-dump.html)

Before rollback, stop application writes and determine whether 5432 has accepted new data since cutover. If it has, back up 5432 and reconcile those changes before reopening the source. If the source snapshot is safe to reopen, run the following in the Windows owner context.

```powershell
.\start-be08.ps1 -Stop
.\start-be08.ps1 -LegacySource -TwilioVerify
```

Omit `-TwilioVerify` to roll back in fully synthetic mode. To return to 5432, stop the launcher again and omit `-LegacySource`. The older source listener is started only for explicit recovery.

The PostgreSQL regression uses `test` and a dedicated fixture role. On the 5432 service it accepts empty `etf_phase02_suite_local` and `etf_phase02_migration_local` databases for the Phase 02 tests, plus empty `etf_be01_migration`, `etf_be03_migration` and `etf_be09_suite` databases for the migration and V9 integrity tests. Keep test credentials in process variables and disable the fixture login after use. CI retains its disposable 55449 service.
