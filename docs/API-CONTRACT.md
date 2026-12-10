# ETF Loans REST API

Verified against the Spring controllers, DTOs, services and checked-in migrations for BE-09C. This describes the repository API. Deployment and provider acceptance are tracked in [Deployment](DEPLOYMENT.md).

## Transport and authentication

Use JSON over HTTPS for hosted environments and the loopback URL advertised by the local launcher. API paths start with `/api`. Borrower resources and `GET /api/auth/me` require `Authorization: Bearer <accessToken>`. The token is an opaque, revocable database-backed session and defaults to 720 hours. The server derives the borrower UUID from the token. An inactive user, expired or revoked session, or missing token cannot access protected resources. There is no refresh endpoint. Keep tokens in secure client storage and out of URLs and logs. CORS uses explicit origins, allows authorization and idempotency headers, and exposes `Location`.

| Method and path | Request | Result |
|---|---|---|
| GET `/api/health` | Public | 200 if the runtime DB connection validates, otherwise 503. Returns `status`, `service`, `version` and optionally `mode` (`local-synthetic` or `local-hybrid`). |
| POST `/api/auth/otp/send` | `mobileNumber` | 200 challenge |
| POST `/api/auth/otp/resend` | `mobileNumber, challengeId` | 200 new challenge |
| POST `/api/auth/otp/verify` | `mobileNumber, challengeId, otp` | 200 session |
| POST `/api/auth/password/{flow}/start` | `mobileNumber` and `password` for login | 200 challenge |
| POST `/api/auth/password/{flow}/resend` | `mobileNumber, challengeId` | 200 new challenge for that flow |
| POST `/api/auth/password/{flow}/verify` | `mobileNumber, challengeId, otp` | 200 session for login or `{grantToken}` for registration/recovery |
| POST `/api/auth/password/{flow}/complete` | `grantToken, password` | 204 for registration/recovery. Sign in separately to obtain a session. |
| GET `/api/auth/me` | Bearer | 200 user |
| POST `/api/auth/logout` | Bearer when available | 200 `{message}`. Revokes a matching session and tolerates repeated calls. |

Accepted flows are `login`, `registration` and `recovery`. Mobile numbers are 10 digits beginning with 6–9. The challenge response has `success, message, challengeId, expiresInSeconds, resendAfterSeconds`. Local/test mock mode can add `developmentOtp`. A session response has `success, message, accessToken, tokenType, expiresInSeconds, user`. The user fields are `id, mobileNumber, name, newUser`. OTPs are six digits with a five-minute default expiry, five attempts per challenge, and a 30-second default resend interval. Local mock cooldown can differ. Default in-process mobile limits are three sends and ten verify attempts per 15 minutes. Challenges and the five-minute password grants are purpose-bound and single-use. A new password requires at least 12 characters and at most 72 UTF-8 bytes. Password completion revokes existing sessions and consumes the grant. Legacy OTP login applies to accounts without password credentials.

In Verify mode, Spring converts the existing Indian mobile key to `+91` E.164 for Twilio. Twilio generates and checks the six-digit SMS code. A matched `approved` response is required before a session or password grant can be issued. A successful resend replaces the application challenge ID. If Twilio keeps its verification SID, the original local expiry and accumulated attempts carry forward. Twilio may send the same code again during its validity window.

After password validation, login reports provider throttling as HTTP 429 with `Retry-After` and reports unavailable delivery, including an excluded Twilio trial recipient, as HTTP 503. Anonymous start and resend responses stay generic when delivery is unavailable or suppressed. Registration delivers codes only for new numbers and active accounts without a password. Password-enabled accounts use sign-in or recovery. Borrowers who receive no SMS can retry the appropriate flow after the applicable cooldown or verification window.

Controller errors commonly return `{message}`. Use the HTTP status, including 400 for invalid input, 401 for invalid credentials/session, 404 for missing or inaccessible resources where applicable, 409 for state or request conflicts, 429 with `Retry-After` for throttling, and 503 for unavailable services. Framework-level errors can have a different shape.

## Borrower resources

All routes below are relative to `/api/borrower` and require Bearer authentication. Identifiers are UUIDs. Loan and payment amounts suffixed with `Paise` are integer paise. Keep each idempotency key stable across retries of the same request and create a new key for a different operation.

| Method and path | Request and response |
|---|---|
| POST, GET, PATCH `/profile` | POST takes `fullName, dateOfBirth, employment, monthlyIncome, externalEmi, pan, panConsent` and returns 201. PATCH takes `employment, monthlyIncome, externalEmi`. Employment is `SALARIED` or `SELF_EMPLOYED`. Income and external EMI are decimal strings. GET/PATCH return 200. Responses return a profile with `maskedPan`. |
| POST `/eligibility/assessments` | `kind` (`initial` or `recheck`), `consentVersion: 1`, and an `Idempotency-Key` of 1–128 characters from `A-Za-z0-9._~-`. A pending assessment returns 202 and `Location`. Other returned states use 200. |
| GET `/eligibility/assessments/{id}`, GET `/eligibility/assessments/current` | Returns the assessment, including `id, state, synthetic` and available `decision, creditScore, checkedAt, expiresAt, offer`. The same 202/200 rule applies. |
| GET `/loans/offers/{offer}/options`, POST `/loans/offers/{offer}/quotes`, GET `/loans/quotes/{id}` | Options contain amounts and plans. POST takes `amountPaise, months` and `Idempotency-Key`; POST/GET return the quote with pricing version, expiry, charges, repayment totals and schedule. The checked-in pricing is synthetic. |
| GET `/loans/offers/{offer}/verification` | Checklist keyed by verification step. |
| POST `/loans/offers/{offer}/verification/{kind}/attempts` | `kind` is `bank`, `aadhaar` or `face`. Send a UUID `Idempotency-Key` and `consentVersion: 1`. Bank also requires `fixture: "demo-bank-v1"`. Returns `id, status, canRetry, lastFourDigits`. |
| POST `/loans/offers/{offer}/verification/face/attempts/{id}/complete`, GET `/loans/offers/{offer}/verification/aadhaar` | Returns the same result fields. Face completion takes an empty body. |
| GET, PUT `/loans/offers/{offer}/verification/address` | `street, city, state, pin, housing, employer` and optional `role`. GET returns the saved address or 204. PUT returns 204. Current verification requires the synthetic adapter and a synthetic offer. |
| POST `/loans/quotes/{quote}/documents`, GET `/loans/quotes/{quote}/documents/{kind}` | Create synthetic KFS/agreement metadata with version, SHA-256 digests, APR and verification status. GET returns an `application/pdf` document for `kfs` or `agreement`. |
| POST `/loans/quotes/{quote}/applications`, GET `/loans/applications/{reference}`, GET `/loans/applications/latest` | Submit `accepted, version, kfsSha256, agreementSha256` with `Idempotency-Key`. Returns `reference, quoteId, principalPaise, months, status, submittedAt`. Latest returns 204 if absent. Acceptance requires the synthetic flag and an isolated local or test profile. |
| GET `/loans/servicing`, GET `/loans/servicing/{loanId}` | Local synthetic overview and detail, including credit exposure, activity and installment data. |
| POST `/loans/servicing/{loan}/payments`, GET `/loans/servicing/{loan}/payments/{id}` | Local synthetic only. POST takes UUID `Idempotency-Key`, `installmentNumber` and `scenario` (`succeeded`, `failed`, `pending`). Returns attempt ID, status, installment number, due date, amounts, timestamps and `closedLoan`. |
| GET `/notifications`, PUT `/notifications/{id}/read` | With local payments enabled, returns the caller's notices or the persisted `readAt`. |
| GET, POST `/account/deletion-requests`, PUT `/account/deletion-requests/{id}/cancel` | With local payments enabled, lists open requests, creates one with UUID `Idempotency-Key` and `confirmation: "DELETE"`, or cancels the request. A request records intent and can be gated by outstanding activity. |

Field-level constraints and response records live in the [controllers](../etf-loans-backend/src/main/java/com/etfloans/backend/controller/) and [DTOs](../etf-loans-backend/src/main/java/com/etfloans/backend/dto/). See the [BE-08 V9 proposal](BE-08-V9-PROPOSAL.md) for the synthetic financial workflow and operator-role boundaries.
