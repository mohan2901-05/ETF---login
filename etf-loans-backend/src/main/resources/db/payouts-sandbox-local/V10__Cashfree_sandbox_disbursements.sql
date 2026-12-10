DO $$
BEGIN
    IF current_database() <> 'etf_cf05a_fixture'
        OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet THEN
        RAISE EXCEPTION 'V10 requires the local disposable CF-05A database';
    END IF;
END;
$$;

CREATE TABLE public.cashfree_sandbox_beneficiaries (
    profile_id UUID PRIMARY KEY REFERENCES public.borrower_profiles(user_id),
    beneficiary_id VARCHAR(50) NOT NULL UNIQUE CHECK (beneficiary_id ~ '^[A-Za-z0-9]{1,50}$'),
    fixture_key TEXT NOT NULL CHECK (fixture_key = 'bank_success'),
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (profile_id, beneficiary_id)
);

CREATE TABLE public.cashfree_sandbox_disbursements (
    application_id UUID PRIMARY KEY,
    profile_id UUID NOT NULL,
    beneficiary_id VARCHAR(50) NOT NULL,
    transfer_id VARCHAR(40) NOT NULL UNIQUE CHECK (transfer_id ~ '^[A-Za-z0-9_]{1,40}$'),
    cf_transfer_id TEXT UNIQUE,
    amount_paise BIGINT NOT NULL CHECK (amount_paise >= 100),
    currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
    approved_by NAME NOT NULL DEFAULT session_user,
    approved_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    provider_status TEXT,
    provider_status_code TEXT,
    provider_updated_at TIMESTAMPTZ,
    last_checked_at TIMESTAMPTZ,
    activated_at TIMESTAMPTZ,
    state TEXT NOT NULL CHECK (state IN ('authorized','submitting','uncertain','pending','confirmed','failed','rejected','reversed')),
    FOREIGN KEY (profile_id, application_id) REFERENCES public.loan_applications(profile_id, id),
    FOREIGN KEY (profile_id, beneficiary_id) REFERENCES public.cashfree_sandbox_beneficiaries(profile_id, beneficiary_id),
    CHECK (state <> 'confirmed' OR (cf_transfer_id IS NOT NULL AND
        (provider_status = 'SUCCESS' AND provider_status_code = 'COMPLETED') IS TRUE)),
    CHECK (activated_at IS NULL OR state IN ('confirmed', 'reversed'))
);

CREATE FUNCTION public.cf05a_guard_servicing() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    target UUID;
    payout_state TEXT;
BEGIN
    IF TG_TABLE_NAME = 'loan_reservations' THEN
        target := OLD.application_id;
    ELSIF TG_TABLE_NAME = 'synthetic_payment_attempts' THEN
        SELECT application_id INTO target FROM public.synthetic_loans WHERE id = NEW.loan_id;
    ELSE
        target := NEW.application_id;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('etf-servicing:' || target::text, 0));
    SELECT state INTO payout_state FROM public.cashfree_sandbox_disbursements WHERE application_id = target;
    IF TG_TABLE_NAME = 'loan_reservations' THEN
        IF payout_state IS NOT NULL AND NOT EXISTS (
            SELECT FROM public.synthetic_loans WHERE application_id = target AND payout_state = 'confirmed'
        ) THEN
            RAISE EXCEPTION 'Reservation requires payout disposition';
        END IF;
        RETURN OLD;
    END IF;
    IF payout_state IS NOT NULL AND payout_state <> 'confirmed' THEN
        RAISE EXCEPTION 'Payout requires confirmed beneficiary credit';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER cf05a_guard_activation BEFORE INSERT ON public.synthetic_loans
    FOR EACH ROW EXECUTE FUNCTION public.cf05a_guard_servicing();
CREATE TRIGGER cf05a_guard_reservation BEFORE DELETE ON public.loan_reservations
    FOR EACH ROW EXECUTE FUNCTION public.cf05a_guard_servicing();
CREATE TRIGGER cf05a_guard_repayment BEFORE INSERT OR UPDATE ON public.synthetic_payment_attempts
    FOR EACH ROW EXECUTE FUNCTION public.cf05a_guard_servicing();

REVOKE ALL ON public.cashfree_sandbox_beneficiaries, public.cashfree_sandbox_disbursements FROM PUBLIC;
REVOKE ALL ON FUNCTION public.cf05a_guard_servicing() FROM PUBLIC;

GRANT SELECT, INSERT ON public.cashfree_sandbox_beneficiaries TO borrower_dev_operator;
GRANT SELECT ON public.cashfree_sandbox_disbursements TO borrower_dev_operator;
GRANT INSERT (application_id, profile_id, beneficiary_id, transfer_id, amount_paise, state),
    UPDATE (state, cf_transfer_id, provider_status, provider_status_code, provider_updated_at,
        last_checked_at, updated_at, activated_at)
    ON public.cashfree_sandbox_disbursements TO borrower_dev_operator;
