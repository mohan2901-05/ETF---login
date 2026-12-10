# INT-01A zero-cost provider integration plan

## Evidence and scope

- **Reported approval.** Free provider trials, playgrounds, sandboxes and Firebase Spark. Use provider fixtures and a consented, verified Twilio tester. Production activation, paid usage, live funds and real borrower KYC are outside this phase.
- **Reported provider evidence.** Twilio trial setup complete. Cashfree Secure ID playground passed 9/9. Payment checkout and a success webhook were demonstrated. A Payouts sandbox UPI transfer succeeded. Payouts API and webhook verification remain pending. Firebase Spark was registered without billing and the Android client file was downloaded. ETF application integration requires separate acceptance.
- **Verified in the repository.** Existing OTP issuance, hashing, purpose checks, expiry, single use, rate limits, password grants and sessions stay in Spring. There is one delivery adapter, `MockOtpDeliveryProvider`. Existing KYC and credit adapters and financial fixtures are synthetic. The foundation validates configuration at startup and makes no network requests.
- **Local verification.** Focused baseline passed 50 tests with five PostgreSQL-only skips. The post-change focused run passed 55 with five skips. The full in-memory regression passed 89 with 15 PostgreSQL-only skips after switching Maven to in-process execution to bypass a Windows fork crash. A dummy-value Windows smoke test passed setup and readback for all four products and replacement of the Twilio file.

## Modes and local credentials

| Provider mode | Allowed Spring profiles | Startup behavior |
| --- | --- | --- |
| `synthetic` | `local`, `test` (default) | Existing mock and fixtures follow the BE-09 guards. |
| `provider-sandbox` | `local` (explicit), `qa` (default) | Local feature fixtures are selected independently. Selecting Twilio requires exactly one live OTP adapter and disables mock OTP and demo access. Hosted QA requires live OTP and rejects fixtures. |
| `production` | `production`, `prod` (default) | Requires existing hosted PostgreSQL, HTTPS CORS, direct TLS and one non-mock OTP adapter. Production adapter activation requires separate approval. |

Use the BE-08 launcher for either local mode. `ETF_PROVIDERS_MODE` selects the credential namespace for approved products. Enable a product with `etf.providers.<mode>.<product>.enabled=true`. Spring resolves uppercase environment variables with dots and hyphens replaced by underscores. The Windows Twilio loader sets `ETF_OTP_MOCK_ENABLED=false` while retaining the local eligibility, KYC and lending flags. Each enabled product has `connect-timeout-ms` (default 3000) and `request-timeout-ms` (default 10000). Both must be 100–30000 ms and request must be at least connect. Adapters must apply both budgets and test timeout outcomes. Validation reports only a setting name and a fixed reason. Keep request bodies, provider responses, headers, OTPs and identifiers out of diagnostics.

| Product key | Settings under the product |
| --- | --- |
| `twilio` | `account-sid`, `api-key-sid`, `api-key-secret`, `verify-service-sid`, and sandbox `trial-recipient` (one verified Indian E.164 mobile number). |
| `cashfree-secure-id`, `cashfree-payments`, `cashfree-payouts` | One product-specific `client-id` and `client-secret` per product. Supply sandbox-issued credentials for sandbox. Provider accounts and credentials must be independently provisioned per mode. |
| `firebase` | `project-id` only at this phase. |

Run from the repository root as the intended local Windows user. Select only products with issued sandbox or trial credentials.

```powershell
powershell.exe -NoProfile -File .\tools\provider-credentials.ps1 -Action Setup -Product Twilio
powershell.exe -NoProfile -File .\tools\provider-credentials.ps1 -Action Setup -Product CashfreeSecureId
powershell.exe -NoProfile -File .\tools\provider-credentials.ps1 -Action Setup -Product CashfreePayments
powershell.exe -NoProfile -File .\tools\provider-credentials.ps1 -Action Setup -Product CashfreePayouts
```

Repeat with `-Action Check` to verify that Windows can read the selected file. Setup prompts without echoing values and atomically publishes a separate user-private DPAPI CLIXML file under `.local-dev/provider-sandbox/`. Repeat Twilio setup if an INT-01A sender-number record already exists. The launcher loads Twilio values from the private store into the backend process environment. Use a dedicated Verify service with the standard six-digit SMS code format. Hosted secrets belong in the approved environment-specific secret store. [Twilio Verify API](https://www.twilio.com/docs/verify/api)

## Integration order

1. Complete BE-09D evidence. Obtain the corrected Linux PostgreSQL workflow result with zero skips, investigate the Windows native instability, and repeat authenticated V9 integrity and role verification when the approved `127.0.0.1:55439` database is available. Confirm required remote checks and the applicable Chrome/device and signing acceptance before rollout. The INT-01A port probe found no listener. No separate BE-09D closure evidence was found in the repository.
2. DB-01 must approve the hosted schema and migration manifest, runtime/owner grants, restore rehearsal and recovery plan before hosted integration. V1–V2 are in the default Flyway location, V3–V6 in `borrower-local`, V7 in `loan-acceptance-local`, V8 in `loan-servicing-local` and V9 in `loan-payments-local`. The V7–V9 synthetic tables, functions and grants need explicit review for provider event persistence and reconciliation. DB-01 owns any relocation. Keep runtime Flyway off.
3. Verify a hybrid application sign-in using the approved trial recipient. [Local smoke test](LOCAL-DEVELOPMENT-WINDOWS.md#int-01d-local-provider-modes) [Twilio trial restrictions](https://www.twilio.com/docs/usage/tutorials/how-to-use-your-free-trial-account)
4. Integrate Secure ID using published sandbox fixtures. Confirm account-scoped API access, each endpoint and version, consent, minimal data and retention, and server-side result binding before writing an adapter. Playground evidence does not verify merchant credentials. [Cashfree Secure ID playground](https://www.cashfree.com/devstudio/secureid)
5. Connect sandbox checkout and signed payment callbacks after approving order correlation and durable replay handling. Verify the Payouts V2 sandbox API and webhook independently, using the selected UPI workflow and a synthetic beneficiary. Recover ambiguous outcomes by status query and reconcile duplicate, delayed and out-of-order events. [Cashfree Create Order](https://www.cashfree.com/docs/api-reference/payments/latest/orders/create-order) [Cashfree Payouts V2](https://www.cashfree.com/docs/api-reference/payouts/v2/payouts-api-v2-new)
6. For Firebase Cloud Messaging, verify that the downloaded `google-services.json` identifies the Spark project and the current Android application ID `com.example.etf_loans`. When the Flutter integration is approved, use that project's Android client config, add Firebase initialization and request notification permission as applicable. First test with a Firebase Console message. For backend sends, use HTTP v1 from a trusted server with short-lived OAuth via approved keyless Application Default Credentials where supported. No service-account private key is needed for this phase. Design authenticated device-token registration, refresh and logout revocation, and send generic notifications that deep-link to the authenticated inbox. [Firebase Flutter setup](https://firebase.google.com/docs/flutter/setup) [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api)

See [integration requirements and the current adapter/API map](INTEGRATION-READINESS.md).
