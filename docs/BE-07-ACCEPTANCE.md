# BE-07 isolated Chrome acceptance

Use the approved V8 migration and [scoped grants](BE-07-V8-runtime-grants.sql) on `etf_be07`, PostgreSQL 55438. The QA-06A launcher selects a separate directory, credentials, process records, database, backend port 8088 and Chrome origin 7368 when `-Servicing` is present.

## Prepare and run

From the repository root, with PostgreSQL 18, Java, Maven and Node available:

```powershell
$dest = New-Item -ItemType Directory -Force -Path .local-dev/qa07a/backend
Copy-Item -LiteralPath etf-loans-backend/pom.xml,etf-loans-backend/src -Destination $dest.FullName -Recurse -Force
$env:MAVEN_OPTS = '-Daether.syncContext.named.factory=noop -Xmx512m'
mvn -o -B -f (Join-Path $dest.FullName 'pom.xml') '-Dtest=AuthenticationEnvironmentTests,LoanAcceptanceServiceTests,EligibilityProviderIsolationTests' package

Push-Location etf-loans-flutter
try {
    cmd /c flutter build web --no-pub --no-web-resources-cdn --no-wasm-dry-run --pwa-strategy=none --no-tree-shake-icons --output=.dart_tool/be07-web --dart-define=API_BASE_URL=http://127.0.0.1:7368 --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true --dart-define=SYNTHETIC_LOAN_SERVICING=true
} finally { Pop-Location }

.\qa06a.ps1 -Servicing -Action Setup
.\qa06a.ps1 -Servicing -Action Start
.\qa06a.ps1 -Servicing -Action Verify
.\qa06a.ps1 -Servicing -Action Stop
```

The [QA-06A guide](BE-06-ACCEPTANCE.md) shows the direct cached Dart fallback if the Flutter batch launcher stalls. Use the BE-07 build arguments above. After one-time setup and builds, `Start` is the one-command launcher. `Verify` starts the services if needed and exercises the live backend through the Chrome origin.

Run `Stop` before repackaging this JAR. Windows can hold the JAR open while the QA backend is running.

## Fixtures and walkthrough

Register synthetic borrowers using the fixture inputs in the [BE-06 guide](BE-06-ACCEPTANCE.md). Use separate accounts for empty, submitted and activated states. The `Verify` smoke registers fresh synthetic accounts, prepares competing ₹50,000 six-month quotes and checks that only one submits. It checks that ₹50,000 transfers from reserved to outstanding exactly once while available credit stays constant. The accepted repayment is ₹56,000 with five ₹9,333 installments and a ₹9,335 final installment. The seeded V7 upgrade fixture has historical dates and inert hash fixtures. It is reserved on upgrade and can be canceled after the activation refusal.

1. Open `http://127.0.0.1:7368`. Check ETF-028 Home and ETF-029 empty Loans. Select **See my limit** to return Home. Open ETF-031 and verify the masked identifiers, borrower details, financial update, legal links and sign-out.
2. Complete the synthetic checklist and consent. Verify the submitted row in Loans and reopen the receipt after sign-out and sign-in. Verify Home shows the reserved principal and the new-loan action is unavailable.
3. Copy the synthetic borrower ID from the authenticated `/api/auth/me` response in DevTools and the application ID from ETF-027. Use the following operator commands with those fixture UUIDs:

```powershell
.\qa06a.ps1 -Servicing -Action Activate -Borrower $borrowerId -Application $applicationId
# For a separate, still-submitted fixture:
.\qa06a.ps1 -Servicing -Action Cancel -Borrower $borrowerId -Application $applicationId -Reason operator_cancelled
```

4. Switch between Home and Loans to refresh. Open ETF-030 and confirm the principal, total remaining, first unpaid installment, due dates and each expanded principal/interest breakdown. Verify canceled submissions remain in history and release their reserved credit.
5. Compare ETF-028, 029 and 031 with the supplied screenshots at 390 CSS pixels. Verify keyboard focus, 320 CSS pixels with enlarged text, and the desktop tabs. Compare ETF-030 to the ETF-025 schedule and ETF-024 summary because no ETF-030 reference screenshot was supplied.

## Changed files

- Backend: `AuthenticationEnvironment.java`, `LoanAcceptanceRepository.java`, `EligibilityService.java`, `LoanAcceptanceService.java`, `LoanServicingController.java`, `AuthenticationEnvironmentTests.java`, and `V8__Create_synthetic_loan_servicing.sql`.
- Flutter: `home_screen.dart`, `borrower_dashboard.dart`, `borrower_account_tabs.dart`, `loan_servicing.dart`, `api_loan_quote_service.dart`, and `borrower_dashboard_test.dart`.
- QA: `qa06a.ps1`, `serve-local-web.mjs`, `tools/ProvisionBe06.java`, `tools/OperateBe07.java`, `tools/qa05a-smoke.mjs`, and the V7 upgrade fixture and V8 grant SQL. Planning and evidence are in the master plan, the V8 approval record and this guide.
