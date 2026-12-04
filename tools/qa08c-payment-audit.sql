BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;

SELECT current_database(), inet_server_port(), pg_is_in_recovery(), pg_postmaster_start_time(),
       current_setting('io_method'), current_setting('shared_buffers'), current_setting('logging_collector');

SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole,
       rolpassword IS NOT NULL AS has_password
FROM pg_authid
WHERE rolname IN ('borrower_dev_admin','borrower_dev_owner','borrower_dev_runtime','borrower_dev_operator')
ORDER BY rolname;

SELECT l.id, l.application_id, l.activated_at, c.closed_at, r.application_id IS NOT NULL AS reservation_held
FROM public.synthetic_loans l
LEFT JOIN public.synthetic_loan_closures c ON c.loan_id = l.id
LEFT JOIN public.loan_reservations r ON (r.profile_id, r.application_id) = (l.profile_id, l.application_id)
WHERE (l.profile_id,l.application_id,l.id) = (:'borrower'::uuid, :'application'::uuid, :'loan'::uuid);

SELECT p.id, p.installment_number, p.scenario, p.status, p.created_at, p.resolved_at, p.resolved_by,
       i.principal_paise, i.interest_paise, i.total_paise
FROM public.synthetic_payment_attempts p
JOIN public.loan_installments i ON (i.loan_id,i.number) = (p.loan_id,p.installment_number)
WHERE p.profile_id = :'borrower'::uuid AND p.loan_id = :'loan'::uuid
ORDER BY p.created_at,p.id;

SELECT n.kind, n.source_id, n.created_at, n.read_at
FROM public.borrower_notifications n
WHERE n.user_id = :'borrower'::uuid AND (
    n.source_id = :'loan'::uuid OR EXISTS (
        SELECT FROM public.synthetic_payment_attempts p
        WHERE p.profile_id = n.user_id AND p.loan_id = :'loan'::uuid AND p.id = n.source_id))
ORDER BY n.created_at,n.id;

WITH schedule AS (
    SELECT i.*, EXISTS (
        SELECT FROM public.synthetic_payment_attempts p
        WHERE p.loan_id = i.loan_id AND p.installment_number = i.number AND p.status = 'succeeded'
    ) AS paid
    FROM public.loan_installments i JOIN public.synthetic_loans l ON l.id = i.loan_id
    WHERE l.profile_id = :'borrower'::uuid AND i.loan_id = :'loan'::uuid
)
SELECT count(*) FILTER (WHERE paid) AS paid_count, count(*) AS installment_count,
       sum(principal_paise) AS original_principal_paise, sum(total_paise) AS original_repayment_paise,
       coalesce(sum(principal_paise) FILTER (WHERE NOT paid),0) AS outstanding_principal_paise,
       coalesce(sum(total_paise) FILTER (WHERE NOT paid),0) AS remaining_repayment_paise
FROM schedule;

SELECT approved_limit_paise FROM public.eligibility_assessments a
JOIN public.borrower_profiles b ON (b.user_id,b.financial_revision) = (a.profile_id,a.financial_revision)
WHERE a.profile_id = :'borrower'::uuid AND state = 'COMPLETED' AND decision = 'ELIGIBLE'
    AND synthetic AND result_expires_at > now()
ORDER BY a.created_at DESC LIMIT 1;

COMMIT;
