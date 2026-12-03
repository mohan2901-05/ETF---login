BEGIN;

-- Isolated migration fixture. The accepted first due date is deliberately past.
INSERT INTO loan_quotations
    (id, profile_id, financial_revision, assessment_id, idempotency_key, principal_paise,
     tenure_months, pricing_version, created_at, expires_at, quote_terms)
SELECT '00000000-0000-0000-0000-000000070001',
       '00000000-0000-0000-0000-000000060001', 0, '00000000-0000-0000-0000-000000060002',
       'qa07-migration-fixture', 1000000, 6, 'qa07-migration-fixture',
       '2025-01-01 00:00:00+00', '2025-01-01 01:00:00+00',
       jsonb_build_object(
           'id', '00000000-0000-0000-0000-000000070001',
           'offerReference', '00000000-0000-0000-0000-000000060003',
           'pricingVersion', 'qa07-migration-fixture', 'expiresAt', '2025-01-01T01:00:00Z',
           'principalPaise', 1000000, 'months', 6, 'totalRepaymentPaise', 1120000,
           'interestPaise', 120000, 'netProceedsPaise', 1000000, 'regularEmiPaise', 186600,
           'finalEmiPaise', 187000, 'monthlyFlatRatePercent', 2, 'firstDueDate', '2025-02-01',
           'charges', '[]'::jsonb, 'schedule', jsonb_agg(jsonb_build_object(
               'number', n, 'dueDate', ('2025-01-01'::date + make_interval(months => n))::date,
               'principalPaise', case when n = 6 then 167000 else 166600 end,
               'interestPaise', 20000, 'amountPaise', case when n = 6 then 187000 else 186600 end
           ) order by n))
FROM generate_series(1, 6) s(n)
ON CONFLICT (id) DO NOTHING;

INSERT INTO loan_quote_documents
    (quote_id, policy_version, created_at, apr_percent, kfs_pdf, kfs_sha256, agreement_pdf, agreement_sha256)
SELECT '00000000-0000-0000-0000-000000070001', 'qa07-hash-preservation', '2025-01-01 00:00:00+00', 0,
       kfs, sha256(kfs), agreement, sha256(agreement)
FROM (SELECT convert_to('QA V7 KFS hash fixture', 'UTF8') AS kfs,
             convert_to('QA V7 agreement hash fixture', 'UTF8') AS agreement) bytes
ON CONFLICT (quote_id) DO NOTHING;

INSERT INTO loan_applications
    (id, profile_id, quote_id, idempotency_key, request_sha256, consent_version, submitted_at, status)
VALUES ('00000000-0000-0000-0000-000000070002', '00000000-0000-0000-0000-000000060001',
        '00000000-0000-0000-0000-000000070001', 'qa07-migration-fixture',
        sha256(convert_to('QA migration fixture', 'UTF8')), 'qa07-hash-preservation', '2025-01-01 00:01:00+00', 'submitted')
ON CONFLICT (id) DO NOTHING;

COMMIT;
