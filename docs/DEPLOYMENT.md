# ETF Loans deployment readiness

BE-09C defines release gates. Hosted environments require approved adapters and separately provisioned infrastructure. See the [REST contract](API-CONTRACT.md) and [Windows developer runbook](LOCAL-DEVELOPMENT-WINDOWS.md).

## Environment selection

| Environment | Backend and client |
|---|---|
| Local and POCO QA | Select `local`. Spring binds to IPv4 loopback and validates the approved local database on 5432. Use the existing web proxy or `adb reverse`. The QA workflow uses its existing debug signer and `tool/qa_android_defines.json`. |
| Automated test | Select `test`. H2 is the default test datasource. Backend CI also provisions disposable PostgreSQL databases on 55449. |
| Hosted QA | The Render blueprint selects `qa`. Use a separate PostgreSQL database, an approved sandbox OTP adapter and HTTPS ingress. Restrict QA access and keep the backend listener off the public network. Configure hosted Flutter web with `ETF_ENV=qa` and the direct HTTPS API origin. |
| Production | Select `production` or `prod`. Use TLS passthrough or re-encryption to the Spring HTTPS listener, with certificate validation. Spring ignores forwarded headers for transport security. Serve the web bundle over HTTPS and set `ETF_ENV=production` and the direct HTTPS API origin. Android release requires an approved production signer and denies cleartext. |

Select exactly one backend environment. Hosted profiles reject mock OTP, demo mode, synthetic flags, runtime Flyway and Hibernate schema writes. Hosted startup requires one live OTP adapter. Twilio Verify has independently configured sandbox and production credentials. Use independent secret stores, database roles, provider accounts and DNS. Use verified database TLS in production (pgJDBC supports `sslmode=verify-full` when the appropriate trust root is configured). The legacy Vercel proxy covers four demo endpoints and requires a demo key. Hosted clients should call the backend directly with explicit CORS origins.

## Configuration and secrets

| Setting | Scope |
|---|---|
| `SPRING_PROFILES_ACTIVE`, `PORT` | Environment and listener port, default 8080. Monitor production over HTTPS. |
| `DB_URL`, `DB_USERNAME`, `DB_PASSWORD` | Explicit hosted runtime connection. Supply passwords separately from the JDBC URL. Use a least-privilege runtime role separate from the migration owner. |
| `ETF_OTP_KEY`, `ETF_SESSION_EXPIRY_HOURS` | Hosted OTP HMAC key (strong random value, at least 32 characters) and existing session setting (keep 720 hours). Coordinate key rotation with outstanding challenges. |
| `CORS_ALLOWED_ORIGINS` | Comma-separated exact HTTPS origins in hosted environments. Include an explicit port if applicable. |
| `SERVER_SSL_KEY_STORE`, `SERVER_SSL_KEY_STORE_TYPE`, `SERVER_SSL_KEY_STORE_PASSWORD`, `SERVER_SSL_KEY_ALIAS` | Spring production TLS inputs for a protected PKCS12 keystore. Verify hostname, certificate chain and renewal. |
| `ETF_DEVICE_DB_URL`, `ETF_DEVICE_DB_USERNAME`, `ETF_DEVICE_DB_PASSWORD`, `ETF_DEV_OTP_KEY`, `ETF_OTP_MOCK_CODE`, `ETF_LOCAL_OTP_COOLDOWN_SECONDS` | Existing local launcher inputs. Keep protected credentials with the existing Windows account. |
| `etf.{pan,eligibility,loan-pricing,verification,loan-acceptance,loan-servicing,payments}.synthetic-enabled` | Backend fixture opt-ins scoped to the existing local and test flows. |
| `API_BASE_URL`, `ETF_ENV`, `USE_MOCK_AUTH`, `SYNTHETIC_LOAN_ACCEPTANCE`, `SYNTHETIC_LOAN_SERVICING`, `SYNTHETIC_PAYMENTS` | Public build-time defines. Use an origin without a trailing slash or path. Hosted builds require mock and synthetic flags off. |
| `ETF_QA_SIGNING`, `ETF_QA_KEYSTORE`, `ETF_QA_STORE_PASSWORD` | Existing debug QA signer. CI decodes `ETF_QA_KEYSTORE_BASE64` from the `android-qa` environment. |
| `ETF_RELEASE_KEYSTORE`, `ETF_RELEASE_STORE_PASSWORD`, `ETF_RELEASE_KEY_ALIAS`, `ETF_RELEASE_SIGNING_SHA256` | Separate production PKCS12 file, password (also the private key password), alias and approved certificate fingerprint (64 hex digits). Use a protected release configuration. Disable `ETF_QA_SIGNING` for release. |

Inject credentials through environment-specific secret stores or protected mounts. Keep secrets out of Git, Flutter defines, client artifacts and logs. Establish rotation, revocation and access ownership. Obtain provider-specific inputs through approved onboarding.

## Flyway inventory

| Location | Inventory |
|---|---|
| `classpath:db/migration` | V1 auth tables, V2 password authentication. Default lookup location. |
| `classpath:db/borrower-local` | V3 borrower profiles, V4 eligibility, V5 quotations, V6 borrower verification. |
| `classpath:db/loan-acceptance-local` | V7 synthetic loan acceptance. |
| `classpath:db/loan-servicing-local` | V8 synthetic loan servicing. |
| `classpath:db/loan-payments-local` | V9 synthetic payments and account management. |

V1–V9 remain intact. Runtime Flyway is disabled. Before an approved migration, have the operator review locations, checksums, history and grants on a disposable restore. The default V1–V2 lookup alone is insufficient for full borrower schema validation. Hosted schema assessment and database relocation belong to DB-01. The existing 55439 cluster remains in place. See the [V9 proposal](BE-08-V9-PROPOSAL.md) and [integration gates](INTEGRATION-READINESS.md).

## Operator runbook

1. Install JDK 17, Maven, Flutter and Android platform tools using the Windows runbook. Run `./start-be08.ps1` for the existing BE-08 web path. Use `./start-be08.ps1 -ApiOnly` for Android QA.
2. Run backend and Flutter regression suites. From `etf-loans-backend`, package the tested JAR using `mvn -B verify` or build the existing Dockerfile in the authorized pipeline. Record artifact digests.
3. With approved settings injected, run `java -jar target/etf-loans-backend-1.0.0.jar` in the target environment. Probe with `curl --fail --show-error https://<api-host>/api/health`. Verify TLS, CORS, Bearer access, challenge delivery and logout using QA accounts. Check provider readiness separately from database health.
4. From `etf-loans-flutter`, the intended web command is `flutter build web --release --dart-define=ETF_ENV=production --dart-define=API_BASE_URL=https://<api-host>`. For Android distribution, verify the signer against the independently recorded fingerprint, application identity, non-debuggable manifest, cleartext policy, version and checksum. Rehearse and accept signing on a device in an authorized release run.
5. Record a recovery point, artifact digests, migration checksums and role state before cutover. With protected PostgreSQL service definitions and password files, use `pg_dump --dbname=service=etf_backup --format=custom --file=<protected-file>` and `pg_restore --list <protected-file>`. Store encrypted, access-controlled backups and capture role and grant definitions separately. Rehearse `pg_restore --exit-on-error --dbname=service=etf_restore <protected-file>` into a new isolated database. Verify schema history, role permissions, accounts, sessions, financial row counts and totals. Agree on and rehearse recovery-point and recovery-time targets with the database owner.
6. For an application-only rollback, stop affected writes, redeploy the prior compatible artifact and settings, then recheck readiness and authentication. If schema or financial state is incompatible, preserve the current snapshot and invoke the approved recovery plan. Reconcile post-recovery-point payments, callbacks and disbursements before resuming writes. Coordinate mobile rollback with signing identity and store versioning.

Focused commands from the respective project directories:

```powershell
cmd /c mvn -B "-Dtest=AuthenticationEnvironmentTests,ProductionTransportTests,SecurityTests,OtpFlowTests,DatabaseReadinessTests" test
cmd /c flutter test --no-pub --concurrency=1 --reporter compact test/deployment_configuration_test.dart
```
