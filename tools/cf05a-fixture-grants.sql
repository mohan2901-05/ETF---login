BEGIN;
DO $$
BEGIN
    IF current_database() <> 'etf_cf05a_fixture'
        OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet
        OR to_regclass('public.cashfree_sandbox_disbursements') IS NULL THEN
        RAISE EXCEPTION 'CF-05A fixture with V10 required';
    END IF;
END;
$$;

REVOKE UPDATE (state, cf_transfer_id, provider_status, provider_status_code, provider_updated_at,
    last_checked_at, updated_at, activated_at) ON public.cashfree_sandbox_disbursements FROM borrower_dev_operator;
REVOKE INSERT ON public.synthetic_loans, public.loan_installments FROM borrower_dev_operator;
GRANT SELECT (id,profile_id,quote_id) ON public.loan_applications TO borrower_dev_operator, cf05a_payout_worker;
GRANT SELECT (id,profile_id,quote_terms,principal_paise,tenure_months) ON public.loan_quotations TO borrower_dev_operator, cf05a_payout_worker;
GRANT SELECT ON public.loan_reservations, public.synthetic_loans TO borrower_dev_operator, cf05a_payout_worker;
GRANT SELECT ON public.cashfree_sandbox_disbursements TO cf05a_payout_worker;
GRANT UPDATE (state, cf_transfer_id, provider_status, provider_status_code, provider_updated_at,
    last_checked_at, updated_at, activated_at) ON public.cashfree_sandbox_disbursements TO cf05a_payout_worker;
GRANT INSERT ON public.synthetic_loans, public.loan_installments TO cf05a_payout_worker;
GRANT SELECT (profile_id, application_id, state) ON public.cashfree_sandbox_disbursements TO borrower_dev_runtime;

-- Match the existing synthetic BE-08 runtime capabilities on this disposable database.
REVOKE CONNECT, TEMPORARY ON DATABASE etf_cf05a_fixture FROM PUBLIC;
GRANT CONNECT ON DATABASE etf_cf05a_fixture TO borrower_dev_runtime, borrower_dev_operator, cf05a_payout_worker;
GRANT USAGE ON SCHEMA public TO borrower_dev_runtime, borrower_dev_operator, cf05a_payout_worker;
GRANT SELECT, INSERT ON users, user_sessions, otp_challenges, password_grants,
    borrower_profiles, eligibility_assessments, loan_quotations, verification_attempts,
    loan_quote_documents, loan_applications, loan_reservations TO borrower_dev_runtime;
GRANT UPDATE (mobile_number, full_name, is_active, password_hash, created_at, updated_at) ON users TO borrower_dev_runtime;
GRANT UPDATE (user_id, token_hash, device_info, ip_address, created_at, last_used_at, expires_at, revoked_at)
    ON user_sessions TO borrower_dev_runtime;
GRANT UPDATE (mobile_number, otp_hash, expires_at, attempt_count, max_attempts, created_at, consumed_at,
    request_ip, delivery_provider, purpose, credential_fingerprint) ON otp_challenges TO borrower_dev_runtime;
GRANT UPDATE (mobile_number, purpose, credential_fingerprint, expires_at, consumed_at) ON password_grants TO borrower_dev_runtime;
GRANT UPDATE (date_of_birth, employment, monthly_income, external_emi, masked_pan, pan_provider_reference,
    pan_verified_at, pan_consent_version, pan_consented_at, created_at, updated_at, financial_revision,
    address_street, address_city, address_pin, address_state, address_housing, employer_name, employment_role,
    address_submitted_at) ON borrower_profiles TO borrower_dev_runtime;
GRANT UPDATE (state, updated_at, result_expires_at, decision, score_metadata, approved_limit_paise,
    affordable_monthly_emi_paise, offer_reference) ON eligibility_assessments TO borrower_dev_runtime;
GRANT UPDATE (state, completed_at) ON verification_attempts TO borrower_dev_runtime;
GRANT SELECT ON synthetic_loans, loan_installments, synthetic_loan_cancellations, synthetic_payment_attempts,
    synthetic_loan_closures, borrower_notifications, account_deletion_requests TO borrower_dev_runtime;
GRANT EXECUTE ON FUNCTION public.be08_start_payment(UUID, UUID, SMALLINT, UUID, TEXT),
    public.be08_mark_notification_read(UUID, UUID), public.be08_deletion_request(UUID, UUID, BOOLEAN)
    TO borrower_dev_runtime;
COMMIT;
