# BE-06 isolated acceptance

The approved [V7 migration](../etf-loans-backend/src/main/resources/db/loan-acceptance-local/V7__Create_synthetic_loan_acceptance.sql), [V7 runtime grant](BE-06-V7-runtime-grants.sql), and [baseline runtime grants](BE-06-V6-baseline-runtime-grants.sql) apply to the isolated `etf_be06` database on 55437. The owner procedure validated Flyway history 1–7, compared seeded V1–V6 rows and history, and verified SELECT/INSERT without UPDATE, DELETE or TRUNCATE on the new tables.

## QA-06A commands

**QA-06B closure.** The user confirmed Chrome acceptance and a successful team demo on 2 December 2026. Recorded evidence includes 15 passing JVM tests, 61 passing PostgreSQL-backed HTTP checks, validated Flyway history V1–V7, preservation of seeded V1–V6 rows and SELECT/INSERT-only V7 grants. Combined Android acceptance remains pending.

Use a separate backend copy and the installed direct Dart toolchain. Existing V5/V6 bundles and configuration retain their paths.

```powershell
$dest = New-Item -ItemType Directory -Force -Path .local-dev/qa06a/backend
Copy-Item -LiteralPath etf-loans-backend/pom.xml,etf-loans-backend/src -Destination $dest.FullName -Recurse -Force
$env:MAVEN_OPTS = '-Daether.syncContext.named.factory=noop -Xmx512m'
mvn -o -B -f (Join-Path $dest.FullName 'pom.xml') '-Dtest=AuthenticationEnvironmentTests,LoanAcceptanceServiceTests,EligibilityProviderIsolationTests' package

Push-Location etf-loans-flutter
try {
    $flutter = 'D:\tools\flutter\flutter'
    $env:FLUTTER_ROOT = $flutter
    & "$flutter\bin\cache\dart-sdk\bin\dart.exe" `
        "--packages=$flutter\packages\flutter_tools\.dart_tool\package_config.json" `
        "$flutter\packages\flutter_tools\bin\flutter_tools.dart" `
        --no-version-check build web --no-pub --no-web-resources-cdn --no-wasm-dry-run `
        --pwa-strategy=none --no-tree-shake-icons --output=.dart_tool/be06-web `
        --dart-define=API_BASE_URL=http://127.0.0.1:7367 --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true
} finally { Pop-Location }

.\qa06a.ps1 -Action Setup     # One-time owner provisioning
.\qa06a.ps1 -Action Start     # Starts or reuses the three isolated services
.\qa06a.ps1 -Action Verify    # Starts as needed, then runs qa05a-smoke.mjs --be06
.\qa06a.ps1 -Action Stop      # Stops acceptance processes and preserves the database
```

Setup uses DPAPI-protected fixture credentials and QA-05A's synchronous PostgreSQL I/O. The runtime caps PostgreSQL shared buffers at 32 MiB, Java heap at 384 MiB and JDBC pool size at three. Verify uses the owner only to expire one unsubmitted smoke fixture with a dedicated idempotency key. Standard smoke can also use `--wait-expiry`.

The QA-06A run passed 15 focused JVM tests and 61 PostgreSQL-backed HTTP checks, including independent Actual/365 APR rounding, original PDF hashes, consent mismatch, concurrent replay, ownership, expiry, revision and relogin recovery. Headless Chrome mounted the compiled app at port 7367. The interactive browser walkthrough below remains available. Flyway reported a compatibility advisory for PostgreSQL 18.7 and completed migration and validation successfully.

## Manual owner procedure

Use a new PostgreSQL 18 cluster under a disposable local directory. Bind it to loopback port 55437. The cluster owner is `be06_owner`. In that cluster, create database `etf_be06` owned by `be06_owner` and create the `be06_runtime` login with no superuser, role creation or database creation privileges. Supply both passwords interactively. The BE-06 backend refuses any database other than `etf_be06` reached through `be06_runtime` on loopback port 55437.

```powershell
$pg = Join-Path $env:ProgramFiles 'PostgreSQL/18/bin'
$cluster = Join-Path $env:TEMP 'etf-be06-v7'
& "$pg/initdb.exe" -D $cluster -U be06_owner -W --auth=scram-sha-256 --locale=C --encoding=UTF8 -c io_method=sync -c shared_buffers=32MB
& "$pg/pg_ctl.exe" -D $cluster -l "$cluster/server.log" -o '-h 127.0.0.1 -p 55437' -w start
& "$pg/psql.exe" -X -h 127.0.0.1 -p 55437 -U be06_owner -d postgres -v ON_ERROR_STOP=1
```

Inside the new cluster's `psql` session:

```sql
CREATE ROLE be06_runtime LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE;
\password be06_runtime
CREATE DATABASE etf_be06 OWNER be06_owner;
\q
```

Build the backend from the repository root and unpack the Flyway classpath into an ignored directory:

```powershell
mvn -f etf-loans-backend/pom.xml -B -DskipTests package
$jar = (Resolve-Path 'etf-loans-backend/target/etf-loans-backend-1.0.0.jar').Path
$classpath = New-Item -ItemType Directory -Path 'etf-loans-backend/target/be06-provision' -Force
Push-Location $classpath.FullName
try { jar xf $jar BOOT-INF/classes BOOT-INF/lib } finally { Pop-Location }
$cp = "$($classpath.FullName)/BOOT-INF/classes;$($classpath.FullName)/BOOT-INF/lib/*"
$env:BE06_OWNER_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'BE-06 owner password' -AsSecureString)).Password
try {
    java -cp $cp tools/ProvisionBe06.java baseline
    java -cp $cp tools/ProvisionBe06.java apply-reviewed-v7
} finally { Remove-Item Env:BE06_OWNER_PASSWORD }
```

Provisioning validates the role, loopback address, port and database. Baseline creates a synthetic borrower, assessment, quote and verification record. The second command compares V1–V6 row and history snapshots across V7 and verifies the V7 runtime grants.

## Start the integrated app

Start the backend in one terminal after supplying the local runtime password and a random development OTP HMAC key:

```powershell
$env:ETF_DEVICE_DB_URL = 'jdbc:postgresql://127.0.0.1:55437/etf_be06'
$env:ETF_DEVICE_DB_USERNAME = 'be06_runtime'
$env:ETF_DEVICE_DB_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'BE-06 runtime password' -AsSecureString)).Password
$env:ETF_DEV_OTP_KEY = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
$env:ETF_OTP_MOCK_CODE = '123456'
$env:ETF_LOCAL_OTP_COOLDOWN_SECONDS = '1'
try {
    java -jar etf-loans-backend/target/etf-loans-backend-1.0.0.jar --spring.profiles.active=local `
      --server.address=127.0.0.1 --server.port=8087 --spring.flyway.enabled=false `
      --spring.jpa.show-sql=false --logging.level.org.springframework.web=WARN `
      --etf.demo.enabled=false --etf.otp.mock-enabled=true --etf.pan.synthetic-enabled=true `
      --etf.eligibility.synthetic-enabled=true --etf.eligibility.synthetic-scenario=financial-fixture `
      --etf.eligibility.synthetic-score-fixture=alternate-742 --etf.loan-pricing.synthetic-enabled=true `
      --etf.verification.synthetic-enabled=true --etf.verification.synthetic-scenario=pass `
      --etf.loan-acceptance.synthetic-enabled=true
} finally { Remove-Item Env:ETF_DEVICE_DB_PASSWORD, Env:ETF_DEV_OTP_KEY }
```

Build the Flutter main entry point in a second terminal and start the dedicated proxy:

```powershell
Set-Location etf-loans-flutter
cmd /c flutter build web --no-pub --output=.dart_tool/be06-web --dart-define=API_BASE_URL=http://127.0.0.1:7367 --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true
Set-Location ..
node serve-local-web.mjs etf-loans-flutter/.dart_tool/be06-web --be06
```

Open `http://127.0.0.1:7367` in Chrome. Register a separate test borrower, use the approved synthetic PAN fixture `ZZZZZ0000Z`, income ₹60,000 and external EMI ₹1,000. Select ₹50,000 for six months. Complete the synthetic checklist. Open both PDFs, save both files, review the terms, check consent and submit. Confirm the application reference in ETF-027. Sign out and back in, then open **Submitted application** from Home and confirm the same reference. PDF download and native document handling are separate platform checks.

From the repository root, run `node tools/qa05a-smoke.mjs --be06` for integrated HTTP checks through the Chrome proxy. Add `--wait-expiry` to exercise real quote expiry. The smoke test also checks prerequisite rejection, both PDF hashes, consent mismatch, concurrent replay, competing key, owner isolation, financial revision, historical PDFs and relogin. The existing QA-05A commands continue to select their original V6 ports by default.

Run PDF/APR service checks and generate fixture images with:

```powershell
mvn -f etf-loans-backend/pom.xml -B '-Dtest=LoanAcceptanceServiceTests,EligibilityProviderIsolationTests' '-Detf.be06.render=true' test
```

The six-month fixture has five ₹9,333 installments and a final ₹9,335 installment. The 2 December 2026 frozen issue date produces 48.43% under Actual/365. A newly generated quote uses its actual persisted proceeds and installment dates. Score fixtures `legacy-699`, `alternate-742` and `unavailable` affect newly computed results and leave saved assessments and pricing rules intact.
