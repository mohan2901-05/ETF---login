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
