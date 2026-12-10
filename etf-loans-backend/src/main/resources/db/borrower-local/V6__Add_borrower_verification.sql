ALTER TABLE borrower_profiles
    ADD COLUMN address_street VARCHAR(200),
    ADD COLUMN address_city VARCHAR(80),
    ADD COLUMN address_state VARCHAR(80),
    ADD COLUMN address_pin VARCHAR(6) CHECK (address_pin ~ '^[0-9]{6}$'),
    ADD COLUMN address_housing VARCHAR(12) CHECK (address_housing IN ('owned', 'rented', 'family', 'company')),
    ADD COLUMN employer_name VARCHAR(120),
    ADD COLUMN employment_role VARCHAR(120),
    ADD COLUMN address_submitted_at TIMESTAMPTZ,
    ADD CHECK (address_submitted_at IS NULL OR (address_street IS NOT NULL AND address_city IS NOT NULL
        AND address_state IS NOT NULL AND address_pin IS NOT NULL AND address_housing IS NOT NULL AND employer_name IS NOT NULL));

CREATE TABLE verification_attempts (
    id UUID PRIMARY KEY,
    profile_id UUID NOT NULL,
    financial_revision BIGINT NOT NULL,
    assessment_id UUID NOT NULL,
    kind VARCHAR(8) NOT NULL CHECK (kind IN ('face', 'aadhaar', 'bank')),
    state VARCHAR(12) NOT NULL CHECK (state IN ('pending', 'completed', 'failed')),
    idempotency_key UUID NOT NULL,
    consent_version SMALLINT NOT NULL CHECK (consent_version > 0),
    consented_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL CHECK (expires_at > created_at),
    completed_at TIMESTAMPTZ,
    synthetic BOOLEAN NOT NULL CHECK (synthetic),
    UNIQUE (profile_id, kind, idempotency_key),
    FOREIGN KEY (profile_id, financial_revision, assessment_id)
        REFERENCES eligibility_assessments(profile_id, financial_revision, id),
    CHECK ((state = 'pending') = (completed_at IS NULL)),
    CHECK (completed_at IS NULL OR (completed_at >= created_at AND completed_at < expires_at))
);

CREATE INDEX verification_attempts_retry_window ON verification_attempts(profile_id, kind, created_at DESC);
CREATE INDEX verification_attempts_offer_status ON verification_attempts(profile_id, assessment_id, kind, created_at DESC);
