-- Review copy. Promote unchanged into a dedicated Flyway location after approval.
ALTER TABLE public.synthetic_loans
    ADD CONSTRAINT synthetic_loans_profile_id_id_unique UNIQUE (profile_id, id);

CREATE TABLE public.synthetic_payment_attempts (
    id UUID PRIMARY KEY,
    profile_id UUID NOT NULL,
    loan_id UUID NOT NULL,
    installment_number SMALLINT NOT NULL,
    idempotency_key UUID NOT NULL,
    scenario TEXT NOT NULL CHECK (scenario IN ('succeeded', 'failed', 'pending')),
    status TEXT NOT NULL CHECK (status IN ('succeeded', 'failed', 'pending')),
    created_at TIMESTAMPTZ NOT NULL,
    resolved_at TIMESTAMPTZ,
    resolved_by NAME,
    UNIQUE (profile_id, idempotency_key),
    UNIQUE (loan_id, id),
    FOREIGN KEY (profile_id, loan_id) REFERENCES public.synthetic_loans(profile_id, id),
    FOREIGN KEY (loan_id, installment_number) REFERENCES public.loan_installments(loan_id, number),
    CHECK (scenario = 'pending' OR scenario = status),
    CHECK ((status = 'pending' AND resolved_at IS NULL AND resolved_by IS NULL)
        OR (status <> 'pending' AND resolved_at >= created_at AND resolved_at IS NOT NULL AND resolved_by IS NOT NULL))
);

CREATE UNIQUE INDEX synthetic_payment_one_live_attempt
    ON public.synthetic_payment_attempts(loan_id, installment_number)
    WHERE status IN ('pending', 'succeeded');

CREATE TABLE public.synthetic_loan_closures (
    loan_id UUID PRIMARY KEY,
    final_payment_id UUID NOT NULL,
    closed_at TIMESTAMPTZ NOT NULL,
    FOREIGN KEY (loan_id, final_payment_id) REFERENCES public.synthetic_payment_attempts(loan_id, id)
);

CREATE TABLE public.borrower_notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.users(id),
    kind TEXT NOT NULL CHECK (kind IN ('eligibility_ready', 'payment_succeeded', 'payment_failed',
        'payment_pending', 'loan_closed')),
    source_id UUID NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    read_at TIMESTAMPTZ,
    UNIQUE (user_id, kind, source_id)
);

CREATE INDEX borrower_notifications_inbox
    ON public.borrower_notifications(user_id, created_at DESC, id DESC);

CREATE TABLE public.account_deletion_requests (
    user_id UUID NOT NULL REFERENCES public.users(id),
    id UUID NOT NULL,
    requested_at TIMESTAMPTZ NOT NULL,
    cancelled_at TIMESTAMPTZ CHECK (cancelled_at >= requested_at),
    PRIMARY KEY (user_id, id)
);

CREATE UNIQUE INDEX account_deletion_one_open
    ON public.account_deletion_requests(user_id) WHERE cancelled_at IS NULL;

CREATE FUNCTION public.be08_notify_eligibility()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF NEW.synthetic AND NEW.state = 'COMPLETED' AND NEW.decision = 'ELIGIBLE' THEN
        INSERT INTO public.borrower_notifications(user_id, kind, source_id, created_at)
        VALUES (NEW.profile_id, 'eligibility_ready', NEW.id, NEW.updated_at)
        ON CONFLICT (user_id, kind, source_id) DO NOTHING;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER be08_eligibility_notification
    AFTER INSERT OR UPDATE OF state ON public.eligibility_assessments
    FOR EACH ROW EXECUTE FUNCTION public.be08_notify_eligibility();

INSERT INTO public.borrower_notifications(user_id, kind, source_id, created_at)
SELECT profile_id, 'eligibility_ready', id, updated_at
FROM public.eligibility_assessments
WHERE synthetic AND state = 'COMPLETED' AND decision = 'ELIGIBLE';

CREATE FUNCTION public.be08_record_payment_event(p_id UUID)
RETURNS void LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    payment public.synthetic_payment_attempts%ROWTYPE;
    application UUID;
    event_time TIMESTAMPTZ;
BEGIN
    SELECT * INTO STRICT payment FROM public.synthetic_payment_attempts WHERE id = p_id;
    event_time := coalesce(payment.resolved_at, payment.created_at);
    INSERT INTO public.borrower_notifications(user_id, kind, source_id, created_at)
    VALUES (payment.profile_id, 'payment_' || payment.status, payment.id, event_time);

    IF payment.status = 'succeeded' AND NOT EXISTS (
        SELECT 1 FROM public.loan_installments AS i
        WHERE i.loan_id = payment.loan_id AND NOT EXISTS (
            SELECT 1 FROM public.synthetic_payment_attempts AS paid
            WHERE paid.loan_id = i.loan_id AND paid.installment_number = i.number AND paid.status = 'succeeded'
        )
    ) THEN
        SELECT application_id INTO STRICT application FROM public.synthetic_loans WHERE id = payment.loan_id;
        INSERT INTO public.synthetic_loan_closures(loan_id, final_payment_id, closed_at)
        VALUES (payment.loan_id, payment.id, event_time);
        DELETE FROM public.loan_reservations WHERE profile_id = payment.profile_id AND application_id = application;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Active loan reservation is missing' USING ERRCODE = '23514';
        END IF;
        INSERT INTO public.borrower_notifications(user_id, kind, source_id, created_at)
        VALUES (payment.profile_id, 'loan_closed', payment.loan_id, event_time);
    END IF;
END;
$$;

CREATE FUNCTION public.be08_start_payment(p_owner UUID, p_loan UUID, p_installment SMALLINT, p_key UUID, p_scenario TEXT)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    payment public.synthetic_payment_attempts%ROWTYPE;
    application UUID;
    next_number SMALLINT;
    event_time TIMESTAMPTZ;
BEGIN
    IF p_owner IS NULL OR p_loan IS NULL OR p_installment IS NULL OR p_installment < 1
        OR p_key IS NULL OR p_scenario IS NULL OR p_scenario NOT IN ('succeeded', 'failed', 'pending') THEN
        RAISE EXCEPTION 'Invalid synthetic payment request' USING ERRCODE = '22023';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('etf-be08:' || p_owner::text, 0));
    SELECT application_id INTO application FROM public.synthetic_loans WHERE profile_id = p_owner AND id = p_loan;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Loan not found' USING ERRCODE = 'P0002';
    END IF;

    SELECT * INTO payment FROM public.synthetic_payment_attempts WHERE profile_id = p_owner AND idempotency_key = p_key;
    IF FOUND THEN
        IF (payment.loan_id, payment.installment_number, payment.scenario)
            IS DISTINCT FROM (p_loan, p_installment, p_scenario) THEN
            RAISE EXCEPTION 'Payment key already used for a different request' USING ERRCODE = 'P0001';
        END IF;
        RETURN payment.id;
    END IF;

    SELECT min(i.number) INTO next_number FROM public.loan_installments AS i
    WHERE i.loan_id = p_loan AND NOT EXISTS (
        SELECT 1 FROM public.synthetic_payment_attempts AS paid
        WHERE paid.loan_id = i.loan_id AND paid.installment_number = i.number AND paid.status = 'succeeded'
    );
    IF next_number IS DISTINCT FROM p_installment
        OR EXISTS (SELECT 1 FROM public.synthetic_payment_attempts
            WHERE loan_id = p_loan AND installment_number = p_installment AND status = 'pending')
        OR NOT EXISTS (SELECT 1 FROM public.loan_reservations WHERE profile_id = p_owner AND application_id = application) THEN
        RAISE EXCEPTION 'Installment unavailable for payment' USING ERRCODE = 'P0001';
    END IF;

    event_time := clock_timestamp();
    INSERT INTO public.synthetic_payment_attempts(id, profile_id, loan_id, installment_number, idempotency_key,
        scenario, status, created_at, resolved_at, resolved_by)
    VALUES (gen_random_uuid(), p_owner, p_loan, p_installment, p_key, p_scenario, p_scenario, event_time,
        CASE WHEN p_scenario <> 'pending' THEN event_time END,
        CASE WHEN p_scenario <> 'pending' THEN session_user END)
    RETURNING * INTO payment;
    PERFORM public.be08_record_payment_event(payment.id);
    RETURN payment.id;
END;
$$;

CREATE FUNCTION public.be08_resolve_payment(p_owner UUID, p_id UUID, p_outcome TEXT)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    payment public.synthetic_payment_attempts%ROWTYPE;
BEGIN
    IF p_owner IS NULL OR p_id IS NULL OR p_outcome IS NULL OR p_outcome NOT IN ('succeeded', 'failed') THEN
        RAISE EXCEPTION 'Invalid synthetic resolution' USING ERRCODE = '22023';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('etf-be08:' || p_owner::text, 0));
    SELECT * INTO payment FROM public.synthetic_payment_attempts WHERE id = p_id AND profile_id = p_owner;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment not found' USING ERRCODE = 'P0002';
    END IF;
    IF payment.scenario <> 'pending' OR payment.status NOT IN ('pending', p_outcome) THEN
        RAISE EXCEPTION 'Payment cannot be resolved to that outcome' USING ERRCODE = 'P0001';
    END IF;
    IF payment.status = 'pending' THEN
        UPDATE public.synthetic_payment_attempts
        SET status = p_outcome, resolved_at = greatest(clock_timestamp(), created_at), resolved_by = session_user
        WHERE id = p_id;
        PERFORM public.be08_record_payment_event(p_id);
    END IF;
    RETURN p_id;
END;
$$;

CREATE FUNCTION public.be08_mark_notification_read(p_owner UUID, p_id UUID)
RETURNS TIMESTAMPTZ LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
    UPDATE public.borrower_notifications SET read_at = coalesce(read_at, clock_timestamp())
    WHERE user_id = p_owner AND id = p_id RETURNING read_at;
$$;

CREATE FUNCTION public.be08_deletion_request(p_owner UUID, p_id UUID, p_cancel BOOLEAN)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF p_owner IS NULL OR p_id IS NULL OR p_cancel IS NULL THEN
        RAISE EXCEPTION 'Invalid deletion request' USING ERRCODE = '22023';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('etf-be08:' || p_owner::text, 0));
    IF p_cancel THEN
        UPDATE public.account_deletion_requests SET cancelled_at = coalesce(cancelled_at, greatest(clock_timestamp(), requested_at))
        WHERE user_id = p_owner AND id = p_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Deletion request not found' USING ERRCODE = 'P0002';
        END IF;
    ELSIF NOT EXISTS (SELECT 1 FROM public.account_deletion_requests WHERE user_id = p_owner AND id = p_id) THEN
        IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_owner AND is_active) THEN
            RAISE EXCEPTION 'Account not found' USING ERRCODE = 'P0002';
        END IF;
        IF EXISTS (SELECT 1 FROM public.loan_reservations WHERE profile_id = p_owner)
            OR EXISTS (SELECT 1 FROM public.account_deletion_requests WHERE user_id = p_owner AND cancelled_at IS NULL) THEN
            RAISE EXCEPTION 'Deletion request blocked by existing exposure or request' USING ERRCODE = 'P0001';
        END IF;
        INSERT INTO public.account_deletion_requests(user_id, id, requested_at)
        VALUES (p_owner, p_id, clock_timestamp());
    END IF;
    RETURN p_id;
END;
$$;

CREATE FUNCTION public.be08_guard_reservation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('etf-be08:' || NEW.profile_id::text, 0));
    IF EXISTS (SELECT 1 FROM public.account_deletion_requests WHERE user_id = NEW.profile_id AND cancelled_at IS NULL) THEN
        RAISE EXCEPTION 'Cancel the open deletion request before submitting a new application' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER be08_guard_reservation
    BEFORE INSERT ON public.loan_reservations
    FOR EACH ROW EXECUTE FUNCTION public.be08_guard_reservation();

REVOKE ALL ON public.synthetic_payment_attempts, public.synthetic_loan_closures,
    public.borrower_notifications, public.account_deletion_requests FROM PUBLIC;
REVOKE ALL ON FUNCTION public.be08_notify_eligibility(), public.be08_record_payment_event(UUID),
    public.be08_start_payment(UUID, UUID, SMALLINT, UUID, TEXT), public.be08_resolve_payment(UUID, UUID, TEXT),
    public.be08_mark_notification_read(UUID, UUID), public.be08_deletion_request(UUID, UUID, BOOLEAN),
    public.be08_guard_reservation() FROM PUBLIC;
