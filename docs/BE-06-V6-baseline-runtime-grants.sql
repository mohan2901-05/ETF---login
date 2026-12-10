BEGIN;
REVOKE CONNECT, TEMPORARY ON DATABASE etf_be06 FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT CONNECT ON DATABASE etf_be06 TO be06_runtime;
GRANT USAGE ON SCHEMA public TO be06_runtime;
GRANT SELECT, INSERT ON users, user_sessions, otp_challenges, password_grants,
    borrower_profiles, eligibility_assessments, loan_quotations, verification_attempts TO be06_runtime;
GRANT UPDATE (mobile_number, full_name, is_active, password_hash, created_at, updated_at) ON users TO be06_runtime;
GRANT UPDATE (user_id, token_hash, device_info, ip_address, created_at, last_used_at, expires_at, revoked_at)
    ON user_sessions TO be06_runtime;
GRANT UPDATE (mobile_number, otp_hash, expires_at, attempt_count, max_attempts, created_at, consumed_at,
    request_ip, delivery_provider, purpose, credential_fingerprint) ON otp_challenges TO be06_runtime;
GRANT UPDATE (mobile_number, purpose, credential_fingerprint, expires_at, consumed_at)
    ON password_grants TO be06_runtime;
GRANT UPDATE (date_of_birth, employment, monthly_income, external_emi, masked_pan, pan_provider_reference,
    pan_verified_at, pan_consent_version, pan_consented_at, created_at, updated_at, financial_revision,
    address_street, address_city, address_state, address_pin, address_housing, employer_name, employment_role,
    address_submitted_at) ON borrower_profiles TO be06_runtime;
GRANT UPDATE (state, updated_at, result_expires_at, decision, score_metadata, approved_limit_paise,
    affordable_monthly_emi_paise, offer_reference) ON eligibility_assessments TO be06_runtime;
GRANT UPDATE (state, completed_at) ON verification_attempts TO be06_runtime;
COMMIT;
