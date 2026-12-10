-- Apply as borrower_dev_owner after Flyway V9 on the verified development target.
GRANT SELECT ON public.synthetic_payment_attempts, public.synthetic_loan_closures,
    public.borrower_notifications, public.account_deletion_requests TO borrower_dev_runtime;
GRANT EXECUTE ON FUNCTION public.be08_start_payment(UUID, UUID, SMALLINT, UUID, TEXT),
    public.be08_mark_notification_read(UUID, UUID), public.be08_deletion_request(UUID, UUID, BOOLEAN)
    TO borrower_dev_runtime;
GRANT EXECUTE ON FUNCTION public.be08_resolve_payment(UUID, UUID, TEXT) TO borrower_dev_operator;
