DO $$
BEGIN
    IF current_database() <> 'etf_cf05a_fixture' OR inet_server_port() IS DISTINCT FROM 55451
        OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet THEN
        RAISE EXCEPTION 'V11 requires the disposable FCM-02 cluster on port 55451';
    END IF;
END;
$$;

ALTER TABLE public.user_sessions ADD CONSTRAINT user_sessions_id_owner_key UNIQUE (session_id, user_id);

ALTER TABLE public.borrower_notifications DROP CONSTRAINT borrower_notifications_kind_check;
ALTER TABLE public.borrower_notifications ADD CONSTRAINT borrower_notifications_kind_check
    CHECK (kind IN ('eligibility_ready', 'payment_succeeded', 'payment_failed', 'payment_pending',
        'loan_closed', 'loan_submitted', 'loan_cancelled', 'loan_disbursed', 'emi_reminder'));

CREATE TABLE public.borrower_push_devices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.users(id),
    session_id UUID NOT NULL UNIQUE,
    token_fingerprint BYTEA NOT NULL UNIQUE CHECK (octet_length(token_fingerprint) = 32),
    token_ciphertext BYTEA NOT NULL CHECK (octet_length(token_ciphertext) BETWEEN 29 AND 4124),
    key_version SMALLINT NOT NULL CHECK (key_version > 0),
    generation UUID NOT NULL DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL,
    refreshed_at TIMESTAMPTZ NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL CHECK (expires_at > refreshed_at),
    FOREIGN KEY (session_id, user_id) REFERENCES public.user_sessions (session_id, user_id) ON DELETE CASCADE
);

CREATE INDEX borrower_push_devices_owner ON public.borrower_push_devices (user_id);
CREATE INDEX borrower_push_devices_expiry ON public.borrower_push_devices (expires_at);

CREATE TABLE public.borrower_push_deliveries (
    notification_id UUID NOT NULL REFERENCES public.borrower_notifications(id) ON DELETE CASCADE,
    device_id UUID NOT NULL REFERENCES public.borrower_push_devices(id) ON DELETE CASCADE,
    registration_generation UUID NOT NULL,
    state TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'sending', 'accepted', 'discarded')),
    attempt_count SMALLINT NOT NULL DEFAULT 0 CHECK (attempt_count BETWEEN 0 AND 3),
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    lease_until TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    PRIMARY KEY (notification_id, device_id, registration_generation),
    UNIQUE (notification_id, device_id),
    CHECK ((state = 'sending') = (lease_until IS NOT NULL)),
    CHECK ((state IN ('accepted', 'discarded')) = (completed_at IS NOT NULL))
);

CREATE INDEX borrower_push_deliveries_ready ON public.borrower_push_deliveries (next_attempt_at) WHERE state = 'pending';
CREATE INDEX borrower_push_deliveries_lease ON public.borrower_push_deliveries (lease_until) WHERE state = 'sending';
CREATE INDEX borrower_push_deliveries_device ON public.borrower_push_deliveries (device_id);
CREATE INDEX borrower_notifications_unread_recent ON public.borrower_notifications (created_at, id) WHERE read_at IS NULL;

REVOKE ALL ON public.borrower_push_devices, public.borrower_push_deliveries FROM PUBLIC;

-- Operator and API loan writes both persist their events here. The exception
-- block isolates inbox insertion failures from the financial statement.
CREATE FUNCTION public.fcm11_record_loan_notice()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    CASE TG_TABLE_NAME
        WHEN 'loan_applications' THEN
            INSERT INTO public.borrower_notifications (user_id, kind, source_id, created_at)
            VALUES (NEW.profile_id, 'loan_submitted', NEW.id, NEW.submitted_at)
            ON CONFLICT (user_id, kind, source_id) DO NOTHING;
        WHEN 'synthetic_loans' THEN
            INSERT INTO public.borrower_notifications (user_id, kind, source_id, created_at)
            VALUES (NEW.profile_id, 'loan_disbursed', NEW.id, NEW.activated_at)
            ON CONFLICT (user_id, kind, source_id) DO NOTHING;
        WHEN 'synthetic_loan_cancellations' THEN
            INSERT INTO public.borrower_notifications (user_id, kind, source_id, created_at)
            VALUES (NEW.profile_id, 'loan_cancelled', NEW.application_id, NEW.cancelled_at)
            ON CONFLICT (user_id, kind, source_id) DO NOTHING;
    END CASE;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RAISE LOG 'FCM-02 loan inbox event could not be recorded (SQLSTATE %)', SQLSTATE;
    RETURN NULL;
END;
$$;

CREATE TRIGGER fcm11_application_notice AFTER INSERT ON public.loan_applications
    FOR EACH ROW EXECUTE FUNCTION public.fcm11_record_loan_notice();
CREATE TRIGGER fcm11_disbursement_notice AFTER INSERT ON public.synthetic_loans
    FOR EACH ROW EXECUTE FUNCTION public.fcm11_record_loan_notice();
CREATE TRIGGER fcm11_cancellation_notice AFTER INSERT ON public.synthetic_loan_cancellations
    FOR EACH ROW EXECUTE FUNCTION public.fcm11_record_loan_notice();

CREATE FUNCTION public.fcm11_revoke_push_device()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    DELETE FROM public.borrower_push_devices WHERE session_id = NEW.session_id;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RAISE LOG 'FCM-02 revoked device cleanup failed (SQLSTATE %)', SQLSTATE;
    RETURN NULL;
END;
$$;

CREATE TRIGGER fcm11_revoke_push_device AFTER UPDATE OF revoked_at ON public.user_sessions
    FOR EACH ROW WHEN (NEW.revoked_at IS NOT NULL AND OLD.revoked_at IS DISTINCT FROM NEW.revoked_at)
    EXECUTE FUNCTION public.fcm11_revoke_push_device();

CREATE FUNCTION public.fcm11_generate_emi_reminders(p_days INTEGER)
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    due_on DATE;
    inserted INTEGER;
BEGIN
    IF p_days IS NULL OR p_days NOT BETWEEN 0 AND 7 THEN
        RAISE EXCEPTION 'Invalid EMI reminder window' USING ERRCODE = '22023';
    END IF;
    due_on := (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date + p_days;
    INSERT INTO public.borrower_notifications (user_id, kind, source_id, created_at)
    SELECT loan.profile_id, 'emi_reminder', md5('emi:' || loan.id || ':' || installment.number || ':' || due_on)::uuid,
           statement_timestamp()
    FROM public.loan_installments installment
    JOIN public.synthetic_loans loan ON loan.id = installment.loan_id
    JOIN public.users borrower ON borrower.id = loan.profile_id AND borrower.is_active
    LEFT JOIN public.cashfree_sandbox_disbursements payout ON payout.application_id = loan.application_id
    WHERE installment.due_date = due_on AND (payout.application_id IS NULL OR payout.state = 'confirmed')
      AND NOT EXISTS (SELECT 1 FROM public.synthetic_loan_closures WHERE loan_id = loan.id)
      AND NOT EXISTS (SELECT 1 FROM public.synthetic_loan_cancellations WHERE application_id = loan.application_id)
      AND NOT EXISTS (
          SELECT 1 FROM public.loan_installments earlier
          WHERE earlier.loan_id = loan.id AND earlier.number < installment.number AND NOT EXISTS (
              SELECT 1 FROM public.synthetic_payment_attempts payment
              WHERE payment.loan_id = loan.id AND payment.installment_number = earlier.number AND payment.status = 'succeeded'))
      AND NOT EXISTS (
          SELECT 1 FROM public.synthetic_payment_attempts payment
          WHERE payment.loan_id = loan.id AND payment.installment_number = installment.number
            AND payment.status IN ('pending', 'succeeded'))
    ON CONFLICT (user_id, kind, source_id) DO NOTHING;
    GET DIAGNOSTICS inserted = ROW_COUNT;
    RETURN inserted;
END;
$$;

REVOKE ALL ON FUNCTION public.fcm11_record_loan_notice(), public.fcm11_revoke_push_device(),
    public.fcm11_generate_emi_reminders(INTEGER) FROM PUBLIC;
