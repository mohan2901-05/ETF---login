# BE-08 payments and account management approval

## Verified baseline

V1–V7 define authentication, borrower data, eligibility, quotations, verification and immutable loan acceptance. V8 adds the reservation, activation, installment and cancellation records. The accepted installment schedule holds principal, interest and total in integer paise. BE-07 currently counts all installments as unpaid and all activated loans as active. QA-07C documents the preserved V8 development baseline and the approved development target at `127.0.0.1:55439/etf_borrower_dev`.

The supplied repository references include ETF-032 notifications, ETF-031 Profile and ETF-025 schedule. The master plan lists a deletion reference, but the checked-in set contains only its Profile entry point and site-map route. Use the available reference for the inbox. Apply the existing back bar, spacing, cards, amount typography and confirmation components to ETF-033–035. Treat the standalone deletion, payment and result layouts as proposed compositions.

## Proposed SQL and privileges

[Exact V9 review SQL](BE-08-V9-proposed.sql) and [exact new grants](BE-08-V9-runtime-grants-proposed.sql) are separate. V9 adds an owner/loan unique constraint, four tables, indexes, transaction functions and two triggers. It seeds inbox events from completed synthetic eligible assessments using their persisted timestamps. The existing account, credential, assessment, quote, document, loan and installment rows retain their values. Existing servicing activation and cancellation privileges carry forward. Runtime and operator logins receive no direct write privileges on V9 tables. The owner runs Flyway, validates V1–V8 checksums, and applies grants. Runtime Flyway stays disabled.

## Proposed payment and inbox behavior

- An authenticated borrower previews the earliest unpaid EMI on an owned active loan. They authorize that specific installment. The client submits its number, a UUID retry key and a clearly labeled synthetic scenario. The API reads the amount, principal and interest from the V8 schedule. Earlier-than-due payment of that full installment is allowed in the simulation. Amount overrides, partial payments, multi-EMI payments, late charges and real checkout are outside BE-08.
- The synthetic controls exercise immediate success, immediate failure and pending. A pending order is visible on fresh login and blocks another attempt for its installment. The loopback operator can resolve it explicitly to success or failure. Terminal outcomes remain immutable. An identical operator replay returns the same order. A conflicting resolution is rejected. After failure the borrower can start a new attempt with a new key.
- Replaying the same borrower key and request returns the stored order and its current state, including after closure. Reusing a key with a different installment or scenario conflicts. Concurrent attempts serialize under the borrower transaction lock. A partial unique index permits at most one pending or successful attempt for an installment. Each successful attempt settles the exact accepted principal and interest once. Servicing sums only unpaid installments. The final settlement records closure and releases the matching reservation atomically. Completed loans remain in history.
- Persist one inbox entry for each synthetic eligible result, payment state change and closure. Mark an owned entry read explicitly and retain its first read timestamp. Render eligibility entries as historical results. Any displayed historical amount comes from the associated assessment. Display due dates in the existing Kolkata calendar and inbox timestamps in Asia/Kolkata.
- Expose owner-scoped reads and writes under the existing authenticated borrower API. Unknown and foreign identifiers return the same missing response. The development flag requires local servicing, an exact loopback database/role tuple and synthetic-only operation. Use the SQLSTATE and operation to map validation, missing records and conflicts. Render payment receipts from persisted orders and schedule data.

## Proposed account deletion policy

ETF-033 records a reversible request for review after explicit `DELETE` confirmation. An outstanding reservation blocks submission, covering both submitted applications and active loans. An open request blocks new loan submissions until the borrower cancels it. Use a stable request UUID for replay and keep canceled requests as audit evidence. Borrowers can sign in, cancel the request and access their retained financial history. Request submission makes no changes to the account, credentials, sessions, OTP or financial records. Actual deactivation, final session revocation, retention periods and erasure require a separate approved policy.

## Promotion and acceptance

Take a protected backup and migrate a disposable restore as owner first. Compare the pre- and post-migration durable rows, credential fingerprints, immutable document hashes, schema history and role capabilities. Exercise ownership and replay, competing attempts, pending resolutions in both directions, failure retry, exact final EMI, zero balance, closure, reservation release, deletion gating and fresh login. Exercise the full flow with synthetic fixtures on the disposable copy, then use the owner procedure on the persistent target after approval and a passing rehearsal.

Adapt the existing Windows launcher and local web proxy for one-command startup. Keep the persistent database on port 55439, and guard the rehearsal target separately. Verify integrated Chrome at narrow and desktop widths, including enlarged text. Use the Home bell, Loans detail and Profile actions as entry points. Compare the rendered inbox with ETF-032 and use the documented shared layouts for ETF-033–035.
