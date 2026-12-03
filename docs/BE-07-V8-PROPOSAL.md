# BE-07 V8 approved migration and policy

BE-06 Chrome acceptance and the demo were confirmed by the user. V7 stores submitted applications and immutable document bytes with hashes. Quotations hold the accepted schedule in JSONB, including each principal, interest, total and due date. A regular quote lookup enforces current offer validity, so activation needs a separate owner-scoped historical read.

## Proposed migration

The user approved the corrected SQL and grants on 3 December 2026. The active loan foreign key targets immutable applications. The cancellation table and function below record and release a submitted reservation. The owner applies `db/loan-servicing-local/V8__Create_synthetic_loan_servicing.sql` through Flyway in the isolated QA-07A database. V1–V7 are byte-for-byte intact.

```sql
ALTER TABLE loan_applications
    ADD CONSTRAINT loan_applications_owner_id_unique UNIQUE (profile_id, id);

CREATE TABLE loan_reservations (
    profile_id UUID PRIMARY KEY,
    application_id UUID NOT NULL UNIQUE,
    FOREIGN KEY (profile_id, application_id) REFERENCES loan_applications(profile_id, id)
);

INSERT INTO loan_reservations (profile_id, application_id)
SELECT profile_id, id FROM loan_applications;

CREATE TABLE synthetic_loans (
    id UUID PRIMARY KEY,
    profile_id UUID NOT NULL,
    application_id UUID NOT NULL UNIQUE,
    activated_at TIMESTAMPTZ NOT NULL,
    FOREIGN KEY (profile_id, application_id) REFERENCES loan_applications(profile_id, id)
);

CREATE TABLE loan_installments (
    loan_id UUID NOT NULL REFERENCES synthetic_loans(id),
    number SMALLINT NOT NULL CHECK (number > 0),
    due_date DATE NOT NULL,
    principal_paise BIGINT NOT NULL CHECK (principal_paise > 0),
    interest_paise BIGINT NOT NULL CHECK (interest_paise >= 0),
    total_paise BIGINT NOT NULL CHECK (total_paise = principal_paise + interest_paise),
    PRIMARY KEY (loan_id, number),
    UNIQUE (loan_id, due_date)
);

CREATE TABLE synthetic_loan_cancellations (
    application_id UUID PRIMARY KEY,
    profile_id UUID NOT NULL,
    cancelled_at TIMESTAMPTZ NOT NULL,
    cancelled_by NAME NOT NULL,
    reason TEXT NOT NULL CHECK (reason IN ('missed_first_due_date', 'operator_cancelled')),
    FOREIGN KEY (profile_id, application_id) REFERENCES loan_applications(profile_id, id)
);

CREATE FUNCTION cancel_synthetic_application(p_owner UUID, p_application UUID, p_reason TEXT)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    recorded_at TIMESTAMPTZ;
    recorded_reason TEXT;
BEGIN
    IF p_reason IS NULL OR p_reason NOT IN ('missed_first_due_date', 'operator_cancelled') THEN
        RAISE EXCEPTION 'Invalid synthetic cancellation reason' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended('etf-servicing:' || p_application::text, 0));
    SELECT cancelled_at, reason INTO recorded_at, recorded_reason
    FROM public.synthetic_loan_cancellations
    WHERE profile_id = p_owner AND application_id = p_application;
    IF FOUND THEN
        IF recorded_reason <> p_reason THEN
            RAISE EXCEPTION 'Conflicting synthetic cancellation reason' USING ERRCODE = '22023';
        END IF;
        RETURN recorded_at;
    END IF;

    DELETE FROM public.loan_reservations AS reservation
    WHERE reservation.profile_id = p_owner AND reservation.application_id = p_application
      AND NOT EXISTS (
          SELECT 1 FROM public.synthetic_loans AS loan
          WHERE loan.profile_id = p_owner AND loan.application_id = p_application
      );
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    INSERT INTO public.synthetic_loan_cancellations
        (application_id, profile_id, cancelled_at, cancelled_by, reason)
    VALUES (p_application, p_owner, clock_timestamp(), session_user, p_reason)
    RETURNING cancelled_at INTO recorded_at;
    RETURN recorded_at;
END;
$$;

REVOKE ALL ON loan_reservations, synthetic_loans, loan_installments, synthetic_loan_cancellations FROM PUBLIC;
REVOKE ALL ON FUNCTION cancel_synthetic_application(UUID, UUID, TEXT) FROM PUBLIC;
```

Backfill reserves the original quoted principal by reference. Duplicate legacy owners abort the migration atomically. A duplicate needs an approved resolution before retrying. The schema preserves every accepted document, quote and application. The tables use UUIDs and need no sequence grants.

## Proposed QA provisioning and grants

Reuse the QA-06A owner/runtime split, Flyway validation, loopback process tracking and synthetic authentication in an independent `.local-dev/qa07a` cluster. Proposed ports are PostgreSQL `55438`, API `8088`, and Chrome `7368`. Proposed database and logins are `etf_be07`, `be07_owner`, `be07_runtime`, and `be07_operator`. Keep the existing BE-06 profile guard and add the exact BE-07 database, role and port tuple behind a separate servicing flag. Verify that startup fails closed for mismatched profiles or tuples.

Retain QA-06A's baseline grants and V7 SELECT/INSERT grants for the runtime on the new cluster. Apply these V8 grants as owner. Give the local operator only the columns needed to validate and copy the accepted schedule and to recognize a replay.

```sql
GRANT CONNECT ON DATABASE etf_be07 TO be07_runtime, be07_operator;
GRANT USAGE ON SCHEMA public TO be07_runtime, be07_operator;
GRANT SELECT, INSERT ON loan_reservations TO be07_runtime;
GRANT SELECT ON synthetic_loans, loan_installments TO be07_runtime;
GRANT SELECT ON synthetic_loan_cancellations TO be07_runtime;
GRANT SELECT ON loan_reservations, synthetic_loans, loan_installments TO be07_operator;
GRANT SELECT (id, profile_id, quote_id, submitted_at) ON loan_applications TO be07_operator;
GRANT SELECT (id, profile_id, principal_paise, tenure_months, quote_terms) ON loan_quotations TO be07_operator;
GRANT INSERT ON synthetic_loans, loan_installments TO be07_operator;
GRANT EXECUTE ON FUNCTION cancel_synthetic_application(UUID, UUID, TEXT) TO be07_operator;
```

Grant differences are limited to borrower runtime SELECT on cancellation evidence and operator EXECUTE on the cancellation function. The owner-owned function performs the release and audit insert. Neither login gets direct DELETE permission or direct cancellation writes. Qualify the application and owner in both operator commands. The cancellation CLI checks the accepted first due date before using the `missed_first_due_date` reason. `operator_cancelled` is the explicit synthetic cancellation of any still-submitted application.

## Proposed lifecycle and API behavior

- A valid submission inserts the V7 application and reservation in one transaction under the existing borrower row lock. Check an exact idempotency replay before checking the reservation. A second quote gets a conflict. The reservation primary key is the database backstop for concurrent submissions. Keep BE-06 submit and receipt response shapes.
- Approval and simulated disbursement are one explicit operator command requiring both borrower and application IDs. Activation and cancellation take `pg_advisory_xact_lock(hashtextextended('etf-servicing:' || application_id::text, 0))` before reading state. Return an existing owner-qualified loan on activation replay. Otherwise require the matching reservation and accepted quote in the same transaction. Unique `application_id` and the owner-qualified application foreign key prevent duplicate or cross-owner activation. Loan and installments commit together. The borrower API exposes only owner-scoped reads.
- Copy the accepted schedule exactly. Validate consecutive installment numbers, strictly increasing due dates, count = tenure, first due date = accepted first due date and exact component sums against the accepted quote. Use Asia/Kolkata calendar dates. Allow activation through the day before the first due date even if the offer has expired. Refuse activation on or after that date. The authorized operator may then cancel and release the reservation with persisted owner, application, time, actor and reason. Explicit cancellation also permits a submitted fixture to be withdrawn before its first due date. Concurrent cancellation and activation serialize. Exact cancellation replay returns the original time without affecting a newer reservation. An active loan cannot be canceled. BE-08 can release a paid reservation while preserving the loan and installment history. A single atomic activation records `activated_at` for both simulated approval and disbursement. No money moves.
- While submitted, utilized credit equals the accepted principal and outstanding loan principal is zero. After activation, reserved credit is zero and outstanding principal is the persisted installment principal sum. Remaining repayment is the installment total sum. For a current eligible limit, available credit is `max(0, limit − reserved − outstanding)`. The one-exposure rule can still block a new application when there is unused limit. Treat an expired or absent offer as unavailable, while keeping historical utilization visible. Read related loan, balance and schedule data from one database snapshot. With no payment ledger in BE-07, installments are unpaid. Dates earlier than the current Kolkata day may be displayed as past due, with no charges.
- Add authenticated history and servicing reads under the existing loan API namespace. Derive ownership exclusively from the existing session principal. The history is ordered newest first and derives submitted, canceled and active states from the immutable application, cancellation and activation records. Detail returns persisted active schedules by loan ID and gives the same missing response for unknown and foreign IDs. Keep the current V7 receipt and protected PDF routes intact.

## Acceptance after approval

Use synthetic borrowers for empty, submitted, explicitly activated and late/canceled states. Seed a single V7 row before upgrading and assert its terms and document hashes survive. Test migration rollback on duplicate owners, exact and conflicting submission replay, competing quotes, concurrent activation, activation versus cancellation, late activation refusal, persistent release evidence, owner scoping, balance transfer, final installment rounding, exact schedule persistence, and runtime mutation denial. Run Flutter regression and compare rendered Chrome screens at 390px, 320px with enlarged text, and desktop. ETF-030 has no supplied screenshot. Use the accepted ETF-024/025 review and schedule as its visual basis.
