ALTER TABLE loan_quotations
    ADD CONSTRAINT loan_quotations_owner_id_unique UNIQUE (profile_id, id);

CREATE TABLE loan_quote_documents (
    quote_id UUID PRIMARY KEY REFERENCES loan_quotations(id),
    policy_version VARCHAR(64) NOT NULL CHECK (length(policy_version) > 0),
    created_at TIMESTAMPTZ NOT NULL,
    apr_percent NUMERIC(10, 2) NOT NULL CHECK (apr_percent >= 0),
    kfs_pdf BYTEA NOT NULL CHECK (octet_length(kfs_pdf) BETWEEN 1 AND 2097152),
    kfs_sha256 BYTEA NOT NULL CHECK (octet_length(kfs_sha256) = 32 AND kfs_sha256 = sha256(kfs_pdf)),
    agreement_pdf BYTEA NOT NULL CHECK (octet_length(agreement_pdf) BETWEEN 1 AND 2097152),
    agreement_sha256 BYTEA NOT NULL CHECK (octet_length(agreement_sha256) = 32 AND agreement_sha256 = sha256(agreement_pdf))
);

CREATE TABLE loan_applications (
    id UUID PRIMARY KEY,
    profile_id UUID NOT NULL,
    quote_id UUID NOT NULL UNIQUE REFERENCES loan_quote_documents(quote_id),
    idempotency_key VARCHAR(128) NOT NULL CHECK (idempotency_key ~ '^[A-Za-z0-9_-]{1,128}$'),
    request_sha256 BYTEA NOT NULL CHECK (octet_length(request_sha256) = 32),
    consent_version VARCHAR(64) NOT NULL CHECK (length(consent_version) > 0),
    submitted_at TIMESTAMPTZ NOT NULL,
    status VARCHAR(16) NOT NULL CHECK (status = 'submitted'),
    UNIQUE (profile_id, idempotency_key),
    FOREIGN KEY (profile_id, quote_id) REFERENCES loan_quotations(profile_id, id)
);

REVOKE ALL ON TABLE loan_quote_documents, loan_applications FROM PUBLIC;
