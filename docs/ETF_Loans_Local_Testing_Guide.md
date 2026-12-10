# ETF Loans local testing guide

ETF Loans is a Flutter borrower portal backed by a Java 17 and Spring Boot 3.5.0 REST API. PostgreSQL stores borrower, quote, loan and EMI state. This guide uses locally generated accounts, mock OTP, and synthetic PAN, eligibility, KYC, documents, loan servicing and repayment. Use fictitious information throughout.

## 1. Windows prerequisites

Use Windows 11 and Windows PowerShell 5.1 with .NET Framework 4.8. The handover baseline is Git for Windows 2.56.0, JDK 17.0.12, Maven 3.10.2, Node.js 22.17.0, PostgreSQL 18.7 and Flutter 3.50.1 stable with Dart 3.14.0. Use Chrome or Edge and a webcam for the manual face-capture walkthrough. Add Git, Maven, Node, Flutter and the PostgreSQL `bin` directory to PATH, and set `JAVA_HOME` to the JDK directory. Initial Maven and Flutter dependency resolution uses package repositories. No third-party provider account or credential is needed.

```powershell
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
git --version
& "$env:JAVA_HOME\bin\java.exe" -version
cmd /d /c mvn -v
node.exe --version
psql.exe --version
cmd /d /c flutter --version
```

## 2. Clone the handover

After the owner publishes `qa/synthetic-handover`, accept the private repository invitation using your GitHub account, then authenticate Git HTTPS using Git Credential Manager.

```powershell
git clone --branch qa/synthetic-handover --single-branch https://github.com/mohan2901-05/ETF---login.git ETF-Loans-QA
Set-Location ETF-Loans-QA
git branch --show-current
```

## 3. Provision a local V9 database and backend

Install and start the PostgreSQL 18 Windows service with a loopback listener on port 5432. You need the local PostgreSQL installer account, or another local PostgreSQL superuser, for this one-time setup. If that login already works through local PostgreSQL authentication, omit `-PromptForPassword`. PostgreSQL and application credential files stay on your computer.

```powershell
pg_isready.exe -h 127.0.0.1 -p 5432
.\tools\qa-handover-db.ps1 -PromptForPassword
.\tools\qa08c-credentials.ps1 -Action Health -Handover
```

The setup creates `etf_qa_handover`, a NOLOGIN owner, and separate migration admin, application runtime and loan operator logins. It generates a development OTP key and saves credentials as DPAPI-encrypted secure strings in `.local-dev/handover/credentials.clixml` using your Windows account. Run subsequent commands as the same Windows user from this checkout. Setup packages the Spring Boot JAR and uses Flyway's five reviewed locations with an explicit V9 target. Startup validates the schema with Flyway disabled. V10 and V11 remain deferred.

Rerun setup after changing backend sources. The setup revalidates the existing isolated schema and grants using the credentials it issued. For an already populated Maven cache, add `-Offline`.

## 4. Start the API and Flutter web app

From the repository root, install Flutter dependencies once, then start both services. The first launch builds the web app, enables synthetic loan acceptance, servicing and payments, and serves it through a same-origin API proxy. The launcher binds both services to loopback and disables external provider products, Firebase push and payout integration for this target.

```powershell
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
Push-Location etf-loans-flutter
cmd /d /c flutter pub get
Pop-Location
.\start-be08.ps1 -Handover
Invoke-RestMethod http://127.0.0.1:8090/api/health
Invoke-RestMethod http://127.0.0.1:7370/api/health
Start-Process 'http://127.0.0.1:7370'
```

Expect `status = up` and `mode = local-synthetic` on both health endpoints. Use `.\start-be08.ps1 -Handover -ApiOnly` for backend-only work. To rebuild the web bundle, stop the tracked services and run `.\start-be08.ps1 -Handover -Build`.

## 5. Register, sign in and submit a loan

1. Open the web app, choose the account creation option and use an unused synthetic mobile number from the smoke fixture range `9000051000` through `9000051999`. Enter `123456` when the app requests a code. The local backend supplies this mock value, so there is no SMS to retrieve. Debug builds may display **Development code** on the OTP screen. Choose a new password that meets the form requirements, then sign in with the same mobile number and password and use the same mock code for the new login challenge. Keep the account details locally for re-login.
2. Complete the profile as **QA Acceptance Borrower**, date of birth **13 Feb 1990**, employment **Salaried**, monthly income **₹60,000**, existing monthly EMI **₹1,000** and PAN **ZZZZZ0000Z**. Give the requested synthetic consent.
3. Check eligibility. After the result is complete, select a **₹50,000** loan for **6 months**, then review the quotation, total repayment and installment schedule.
4. Complete the synthetic PAN, Aadhaar, bank, address and face steps as prompted. The bank fixture is `demo-bank-v1` and the masked reference ends in `0123`. The smoke fixture uses Demo Street, Pune, Maharashtra, PIN 411001, Rented, and Demo Employer. Allow the browser to access the webcam and follow the on-screen movement prompts. The automated smoke exercises the synthetic face completion endpoint without a webcam.
5. Open the Key Fact Statement and loan agreement through the review screen. Read and acknowledge the documents, then submit. Record the application reference shown. Sign out and back in to check that the account and submitted activity persist.

## 6. Find and activate the submitted application

Open a new PowerShell terminal in the repository. Use the runtime login for these read-only queries. The operator login is reserved for lifecycle operations.

```powershell
.\tools\qa08c-credentials.ps1 -Action Connect -Role runtime -Handover
```

```sql
SELECT current_database(), current_user, inet_server_port();

SELECT
    id AS application_id,
    profile_id AS borrower_id,
    status,
    submitted_at
FROM public.loan_applications
ORDER BY submitted_at DESC
LIMIT 10;
```

The connection should report `etf_qa_handover`, `etf_qa_handover_runtime` and `5432`. Match your application reference, copy the two UUIDs, then enter `\q` to return to PowerShell. The application row records the submission. The app derives active and closed states from servicing records.

```powershell
$borrowerId = [guid](Read-Host 'Borrower UUID from SQL')
$applicationId = [guid](Read-Host 'Application UUID from SQL')
.\tools\be08-db.ps1 -Handover -Action Activate `
    -Borrower $borrowerId `
    -Application $applicationId
```

Refresh the Loans view and open the active loan. Confirm that the quoted installment schedule appears. Use the operator command while the submission is still eligible for activation. The operator rejects an invalid, canceled or overdue submission.

## 7. Test EMI outcomes and closure

1. Open the first unpaid EMI from the active loan. In **Synthetic outcome** choose **Immediate failure** and submit. Confirm the attempt failed and the balance and paid installment count stayed the same.
2. Retry that EMI with **Pending**. Confirm the UI displays the pending attempt and prevents a second payment while it is unresolved. Connect as runtime again and run the query below. Copy the `payment_id` for your borrower and loan, then enter `\q`.

```sql
SELECT
    id AS payment_id,
    profile_id AS borrower_id,
    loan_id,
    installment_number,
    scenario,
    status,
    created_at
FROM public.synthetic_payment_attempts
WHERE status = 'pending'
ORDER BY created_at DESC;
```

```powershell
$paymentId = [guid](Read-Host 'Pending payment UUID from SQL')
.\tools\be08-db.ps1 -Handover -Action Resolve `
    -Borrower $borrowerId `
    -Payment $paymentId `
    -Outcome failed
```

3. Refresh the payment status and verify that the first EMI remains unpaid. Start a **new** pending attempt for that EMI, query again and use its new ID. The first attempt keeps its failed history.

```powershell
$paymentId = [guid](Read-Host 'New pending payment UUID from SQL')
.\tools\be08-db.ps1 -Handover -Action Resolve `
    -Borrower $borrowerId `
    -Payment $paymentId `
    -Outcome succeeded
```

4. Refresh and confirm the first installment is paid and balances decreased. Choose **Immediate success** on each remaining unpaid installment in schedule order. After the sixth successful installment, confirm zero principal and repayment remaining, all EMIs paid and a closed loan in the history. Keep the browser session available for inspection. Use the app or operator commands for business state changes.

## 8. Automated checks, shutdown and troubleshooting

```powershell
# Full HTTP journey through the web proxy, including activation and closure
.\start-be08.ps1 -Handover -Verify
# API-only lifecycle checks when the web bundle is unavailable
.\start-be08.ps1 -Handover -ApiOnly -Verify
# Stop this checkout's handover backend and proxy
.\start-be08.ps1 -Handover -Stop
```

Use the two smoke modes as alternatives. Each creates fresh synthetic accounts and leaves test evidence in the handover database. Optional source checks use `cmd /d /c mvn test` from `etf-loans-backend`, and `cmd /d /c flutter analyze` and `cmd /d /c flutter test --no-pub --concurrency=1 --reporter compact` from `etf-loans-flutter`.

| Symptom | Check |
| --- | --- |
| PostgreSQL is unavailable or in recovery | Run `pg_isready.exe -h 127.0.0.1 -p 5432`, then the handover credential health command. Review the local PostgreSQL service log and Windows Event Viewer if recovery or native process exits recur. |
| PostgreSQL rejects the login | Verify the local administrator password for provisioning or use the Windows account that created the DPAPI file for routine startup. Keep `-Handover` on database, launcher and operator commands. |
| Startup or proxy fails | Inspect `.local-dev/handover-services/backend.out.log`, `backend.err.log`, `web.out.log` and `web.err.log` in the same directory. Check ports 8090 and 7370 and verify both health URLs. |
| Web build or launcher exits with `0xC0000005` | Run the documented command from a fresh Windows terminal. Check Windows Event Viewer if the error recurs, and use API-only verification to distinguish backend availability from a local tooling failure. |
| Payment remains pending | Reopen the payment or refresh after resolving its exact borrower/payment pair. Confirm the runtime query and operator both used `-Handover`. |

This handover covers synthetic API and web workflows. Existing Twilio Verify and Cashfree Payouts implementations are retained for their separate environments. Firebase live acceptance and the Cashfree Secure ID and Payment Gateway work remain open. Browser walkthrough and physical Android acceptance are separate from the automated HTTP checks.
