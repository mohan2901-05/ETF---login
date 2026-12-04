WITH functions AS (
    SELECT p.*, coalesce(p.proacl, acldefault('f', p.proowner)) AS effective_acl
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname LIKE 'be08\_%'
), tables AS (
    SELECT c.* FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname IN
        ('borrower_notifications','account_deletion_requests','synthetic_loan_closures','synthetic_payment_attempts')
)
SELECT (
    (SELECT count(*) FROM functions) = 7
    AND NOT EXISTS (
        SELECT FROM functions f WHERE pg_get_userbyid(proowner) <> 'borrower_dev_owner'
        OR prosecdef <> (proname <> 'be08_record_payment_event')
        OR proconfig IS DISTINCT FROM ARRAY['search_path=pg_catalog, pg_temp']
        OR EXISTS (SELECT FROM aclexplode(f.effective_acl) acl WHERE acl.grantee = 0)
        OR has_function_privilege('borrower_dev_runtime', f.oid, 'EXECUTE') <>
            (proname IN ('be08_start_payment','be08_mark_notification_read','be08_deletion_request'))
        OR has_function_privilege('borrower_dev_operator', f.oid, 'EXECUTE') <> (proname = 'be08_resolve_payment')
    )
    AND (SELECT count(*) FROM tables) = 4
    AND NOT EXISTS (
        SELECT FROM tables t WHERE pg_get_userbyid(relowner) <> 'borrower_dev_owner'
        OR NOT has_table_privilege('borrower_dev_runtime', t.oid, 'SELECT')
        OR has_any_column_privilege('borrower_dev_runtime', t.oid, 'INSERT,UPDATE')
        OR has_table_privilege('borrower_dev_runtime', t.oid, 'DELETE,TRUNCATE,TRIGGER')
        OR has_any_column_privilege('borrower_dev_operator', t.oid, 'SELECT,INSERT,UPDATE')
        OR has_table_privilege('borrower_dev_operator', t.oid, 'DELETE,TRUNCATE,TRIGGER')
        OR EXISTS (SELECT FROM aclexplode(coalesce(t.relacl, acldefault('r', t.relowner))) acl WHERE acl.grantee = 0)
    )
    AND NOT EXISTS (SELECT FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
                    WHERE n.nspname = 'public' AND NOT c.convalidated)
    AND NOT EXISTS (SELECT FROM public.loan_quote_documents
                    WHERE kfs_sha256 <> sha256(kfs_pdf) OR agreement_sha256 <> sha256(agreement_pdf))
    AND (SELECT array_agg(version::int ORDER BY installed_rank) FROM public.flyway_schema_history WHERE success) =
        ARRAY[1,2,3,4,5,6,7,8,9]
)::text;
