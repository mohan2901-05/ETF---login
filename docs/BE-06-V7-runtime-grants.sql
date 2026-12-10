-- Execute as the migration owner in the isolated V7 database only.
-- The isolated runtime login be06_runtime must already exist.
GRANT SELECT, INSERT ON TABLE public.loan_quote_documents, public.loan_applications TO be06_runtime;
