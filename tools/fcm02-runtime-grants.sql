DO $$
BEGIN
    IF current_database() <> 'etf_cf05a_fixture' OR inet_server_port() IS DISTINCT FROM 55451
        OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet
        OR to_regclass('public.borrower_push_devices') IS NULL THEN
        RAISE EXCEPTION 'Disposable FCM-02 V11 fixture required';
    END IF;
END;
$$;

REVOKE CONNECT, TEMPORARY ON DATABASE etf_cf05a_fixture FROM PUBLIC;
GRANT CONNECT ON DATABASE etf_cf05a_fixture TO fcm02_runtime;
GRANT USAGE ON SCHEMA public TO fcm02_runtime;
GRANT SELECT, INSERT ON users, user_sessions, otp_challenges, password_grants, borrower_profiles,
    eligibility_assessments, loan_quotations, verification_attempts, loan_quote_documents,
    loan_applications, loan_reservations TO fcm02_runtime;
GRANT UPDATE ON users, user_sessions, otp_challenges, password_grants, borrower_profiles,
    eligibility_assessments, verification_attempts TO fcm02_runtime;
GRANT SELECT ON synthetic_loans, loan_installments, synthetic_loan_cancellations, synthetic_payment_attempts,
    synthetic_loan_closures, borrower_notifications, account_deletion_requests TO fcm02_runtime;
GRANT SELECT (profile_id, application_id, state) ON cashfree_sandbox_disbursements TO fcm02_runtime;
GRANT EXECUTE ON FUNCTION public.be08_start_payment(UUID, UUID, SMALLINT, UUID, TEXT),
    public.be08_mark_notification_read(UUID, UUID), public.be08_deletion_request(UUID, UUID, BOOLEAN),
    public.fcm11_generate_emi_reminders(INTEGER) TO fcm02_runtime;

GRANT SELECT, INSERT, DELETE ON borrower_push_devices TO fcm02_runtime;
GRANT UPDATE (token_fingerprint, token_ciphertext, key_version, generation, refreshed_at, expires_at)
    ON borrower_push_devices TO fcm02_runtime;
GRANT SELECT, INSERT ON borrower_push_deliveries TO fcm02_runtime;
GRANT UPDATE (state, attempt_count, next_attempt_at, lease_until, completed_at)
    ON borrower_push_deliveries TO fcm02_runtime;
