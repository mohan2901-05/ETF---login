# QA-07C account persistence and environment continuity

## Read-only findings

| Environment | PostgreSQL target | Users | Active password accounts | Profiles | Active password accounts whose mobile is absent from V8 |
| --- | --- | ---: | ---: | ---: | ---: |
| V5 | `etf_loans_device:5432` | 46 | 20 | 35 | 20 |
| V6 | `etf_loans_device:55435` | 5 | 4 | 5 | 4 |
| V7 | `etf_be06:55437` | 7 | 6 | 5 | 5 |
| V8 | `etf_be07:55438` | 10 | 9 | 8 | |

All four targets connected over loopback with transactions set to read-only. V6–V8 Flyway histories matched their configured versions. V5 had quotation tables and lacked V6 verification tables. Its runtime role did not have access to Flyway history. Two V7 mobiles were also present in V8, and one of those used a different UUID. The comparisons found no shared UUID with different mobiles across the earlier databases and V8. The audit did not identify the individual account behind the report.

Password login looks up the mobile in the configured database and checks that account's status and stored hash. Isolation accounts for the missing earlier accounts. The shared-mobile conflict needs explicit identity reconciliation before assuming credential continuity. The persistence check restarted QA-07A, confirmed a new PostgreSQL start time and healthy backend/web services, and matched all 10 account identities, active/password flags and stored credential fingerprints before and after restart. Only counts and match results were recorded. V6 and V7 returned to their original stopped state.

## Approved persistent development baseline

The user approved a protected clone of the current V8 data as the baseline for separately approved BE-08 and later migrations. Its target is `127.0.0.1:55439/etf_borrower_dev`, in `.local-dev/persistent-dev/postgres`, outside the disposable QA cluster directories. The private directory holds the backup, restore list and Windows DPAPI-protected role credentials. The archive excludes session, OTP challenge and password grant rows, so the clone requires fresh authentication. Use the scoped `borrower_dev_runtime` role for the application and `borrower_dev_operator` for synthetic operator actions. Migrations require the separate admin credential and the `borrower_dev_owner` role.

The clone was restored from `.local-dev/persistent-dev/backups/qa07c-v8-baseline.dump`. All 12 durable tables matched the V8 source, including the complete account records for 10 users, all nine stored password hashes, eight borrower profiles, 11 document records, five applications, two loans and 12 installments. Flyway V1–V8 history and checksums, document digests, validated constraints, runtime/operator permissions and the archive checksum passed. The runtime role read all 10 accounts. The clone has zero sessions, OTP challenges or password grants. The role credentials and backup directories are restricted to the current Windows account. The persistent cluster was stopped after verification. The original V5–V8 environments retain their databases and configuration.

Start the existing persistent cluster from the repository root when needed:

```powershell
$pg = Join-Path $env:ProgramFiles 'PostgreSQL\18\bin'
$dev = (Resolve-Path '.local-dev/persistent-dev').Path
Start-Process -FilePath (Join-Path $pg 'postgres.exe') -ArgumentList @(
    '-D', ('"' + (Join-Path $dev 'postgres') + '"'), '-h', '127.0.0.1', '-p', '55439',
    '-c', 'io_method=sync', '-c', 'shared_buffers=32MB'
) -WindowStyle Hidden -RedirectStandardOutput (Join-Path $dev 'postgres.out.log') `
  -RedirectStandardError (Join-Path $dev 'postgres.err.log')
for ($attempt = 0; $attempt -lt 30; $attempt++) {
    & (Join-Path $pg 'pg_isready.exe') -q -h 127.0.0.1 -p 55439 -t 1
    if ($LASTEXITCODE -eq 0) { break }
    Start-Sleep -Milliseconds 300
}
if ($LASTEXITCODE -ne 0) { throw 'Persistent PostgreSQL is not ready. Inspect postgres.err.log.' }
```

Check that the port is free before starting a stopped cluster. To stop it, use `pg_ctl -D <persistent-dev/postgres> -m fast -w stop` against that cluster's actual absolute data path. Use the existing QA-07A launcher for the current BE-07 app. Its exact database guard still selects QA-07A. Enable this dedicated loopback tuple and scoped role in the approved BE-08 startup configuration before pointing the app at the baseline. Keep runtime Flyway disabled and apply each approved migration as owner, preserving the original Flyway history and checksums.

Before each upgrade, take a protected backup and rehearse both restore and migration on a disposable clone. Validate the migration history, account continuity, foreign keys, immutable document hashes and balance invariants before promoting the upgrade. Keep QA-05A/06A/07A and their backups independently restorable. Generate synthetic fixtures in disposable test databases.

## BE-07 evidence carried forward

The final analyzer comparison reproduced 56 diagnostics. It found zero errors, one pre-existing warning in `loan_review_screen.dart`, 54 pre-existing infos, and one BE-07 info for the Material import in `borrower_account_tabs.dart`. The actionable warning predates BE-07. The user confirmed BE-06 Chrome acceptance and demo completion, and reported that the newly tested BE-07 functionality worked while earlier credentials failed in QA-07A. Automated Chrome captures and PostgreSQL smoke results are recorded separately. The user report did not specify full BE-07 manual walkthrough coverage.

## Earlier account recovery options

- Use the original environment for an account that is still present there. An account without a password hash requires the existing authorized enrollment or recovery path in its own environment. If history continuity is unnecessary, register a separate synthetic account in the selected development environment.
- For continuity, approve a scoped recovery dry run on a disposable clone before any import. Inventory selected identities and dependent borrower profiles, assessments, quotes, durable verification evidence, applications, accepted documents, reservations, cancellations, loans and installments. Carry historical data only when its schema and ownership relationships can be preserved. Validate exact documents, accepted terms and the one-outstanding-exposure rule.
- Compare normalized mobile and UUID independently. Treat the same mobile with different UUIDs, the same UUID with different mobiles, and matching identity keys with divergent hashes or history as explicit conflicts. Verify ownership and select a canonical account before resolving each conflict. Quarantine records whose relationships cannot be reconciled without changing accepted evidence. Keep any approved foreign-key remapping explicit and auditable.
- Copy the chosen stored password hash byte-for-byte through a protected transfer when the destination uses the compatible password verifier. Keep plaintext credentials out of the transfer. Exclude sessions, OTP challenges, password grants and unfinished verification authorization. Require fresh authentication after cutover. Unresolved ownership or multiple outstanding exposures block recovery for the affected account.
