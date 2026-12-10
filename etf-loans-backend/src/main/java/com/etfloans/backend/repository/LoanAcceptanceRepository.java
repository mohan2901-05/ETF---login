package com.etfloans.backend.repository;

import com.etfloans.backend.config.AuthenticationEnvironment;
import com.etfloans.backend.dto.LoanAcceptanceDtos.Application;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.math.BigDecimal;
import java.time.OffsetDateTime;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Optional;
import java.util.UUID;

@Repository
public class LoanAcceptanceRepository {
    public record Artifact(String version, BigDecimal apr, byte[] kfs, byte[] kfsHash,
                           byte[] agreement, byte[] agreementHash) {}
    public record Submission(Application application, byte[] fingerprint) {}

    private static final String APPLICATIONS = """
            select a.id, a.quote_id, a.status, a.submitted_at, a.request_sha256,
                   q.principal_paise, q.tenure_months
            from loan_applications a join loan_quotations q on q.id = a.quote_id
            where a.profile_id = ?
            """;
    private final JdbcClient jdbc;

    public LoanAcceptanceRepository(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    public void requireIsolatedDatabase(boolean servicing) {
        boolean isolated = jdbc.sql("""
                select current_database() = ?
                    and current_user = ?
                    and inet_server_addr() = '127.0.0.1'::inet
                    and inet_server_port() = ?
                    and to_regclass('public.loan_quote_documents') is not null
                    and to_regclass('public.loan_applications') is not null
                    and (not ? or (to_regclass('public.loan_reservations') is not null
                         and to_regclass('public.synthetic_loans') is not null
                         and to_regclass('public.loan_installments') is not null
                         and to_regclass('public.synthetic_loan_cancellations') is not null))
                """).params(servicing ? "etf_be07" : "etf_be06", servicing ? "be07_runtime" : "be06_runtime",
                        servicing ? 55438 : 55437, servicing).query(Boolean.class).single();
        if (!isolated) throw new IllegalStateException("Synthetic acceptance requires its isolated QA database");
    }

    public void requirePaymentsDatabase(int port) {
        requirePaymentsDatabase(port, false);
    }

    public void requirePaymentsDatabase(int port, boolean payoutFixture) {
        requirePaymentsDatabase(port, payoutFixture, false);
    }

    public void requirePushFixture() {
        requirePaymentsDatabase(AuthenticationEnvironment.PUSH_FIXTURE_PORT, false, true);
    }

    private void requirePaymentsDatabase(int port, boolean payoutFixture, boolean pushFixture) {
        boolean isolated = jdbc.sql("""
                select (case when :push then current_database() = 'etf_cf05a_fixture'
                    and current_user = 'fcm02_runtime'
                    and to_regclass('public.borrower_push_devices') is not null
                    and to_regclass('public.borrower_push_deliveries') is not null
                    when :payout then current_database() = 'etf_cf05a_fixture'
                    and current_user = 'borrower_dev_runtime'
                    and to_regclass('public.cashfree_sandbox_disbursements') is not null
                    and has_column_privilege(current_user, 'public.cashfree_sandbox_disbursements', 'state', 'SELECT')
                    when current_database() = 'etf_qa_handover' then current_user = 'etf_qa_handover_runtime'
                    and :port = 5432
                    else current_database() in ('etf_borrower_dev', 'etf_be08_rehearsal')
                    and current_user = 'borrower_dev_runtime' end)
                    and inet_server_addr() = '127.0.0.1'::inet and inet_server_port() = :port
                    and not exists (
                        select from unnest(array['loan_quote_documents','loan_applications','loan_reservations',
                            'synthetic_loans','loan_installments','synthetic_loan_cancellations','synthetic_payment_attempts',
                            'synthetic_loan_closures','borrower_notifications','account_deletion_requests']) as required(name)
                        where to_regclass('public.' || required.name) is null
                    )
                """).param("port", port).param("payout", payoutFixture).param("push", pushFixture)
                .query(Boolean.class).single();
        if (!isolated) throw new IllegalStateException("Synthetic payments require an approved local payment database");
    }

    public boolean hasReservation(UUID owner) {
        return jdbc.sql("select exists(select 1 from loan_reservations where profile_id = ?)")
                .param(owner).query(Boolean.class).single();
    }

    public void reserve(UUID owner, UUID application) {
        jdbc.sql("insert into loan_reservations (profile_id, application_id) values (?, ?)")
                .params(owner, application).update();
    }

    public Optional<Artifact> documents(UUID owner, UUID quote) {
        return jdbc.sql("""
                select d.* from loan_quote_documents d
                join loan_quotations q on q.id = d.quote_id
                where q.profile_id = ? and q.id = ?
                """).params(owner, quote)
                .query((rs, row) -> new Artifact(rs.getString("policy_version"),
                        rs.getBigDecimal("apr_percent"), rs.getBytes("kfs_pdf"), rs.getBytes("kfs_sha256"),
                        rs.getBytes("agreement_pdf"), rs.getBytes("agreement_sha256"))).optional();
    }

    public boolean insertDocuments(UUID owner, UUID quote, Instant now, Artifact documents) {
        return jdbc.sql("""
                insert into loan_quote_documents
                (quote_id, policy_version, created_at, apr_percent, kfs_pdf, kfs_sha256, agreement_pdf, agreement_sha256)
                select id, ?, ?, ?, ?, ?, ?, ? from loan_quotations where profile_id = ? and id = ?
                on conflict (quote_id) do nothing
                """).params(documents.version(), now.atOffset(ZoneOffset.UTC), documents.apr(),
                documents.kfs(), documents.kfsHash(), documents.agreement(), documents.agreementHash(),
                owner, quote).update() == 1;
    }

    public Optional<Submission> byKey(UUID owner, String key) {
        return applications("and a.idempotency_key = ?", owner, key);
    }

    public Optional<Submission> byQuote(UUID owner, UUID quote) {
        return applications("and a.quote_id = ?", owner, quote);
    }

    public Optional<Submission> byReference(UUID owner, UUID reference) {
        return applications("and a.id = ?", owner, reference);
    }

    public Optional<Submission> latest(UUID owner) {
        return applications("order by a.submitted_at desc, a.id desc limit 1", owner);
    }

    private Optional<Submission> applications(String clause, Object... parameters) {
        return jdbc.sql(APPLICATIONS + clause).params(parameters)
                .query((rs, row) -> new Submission(new Application(rs.getObject("id", UUID.class),
                        rs.getObject("quote_id", UUID.class), rs.getLong("principal_paise"),
                        rs.getInt("tenure_months"), rs.getString("status"),
                        rs.getObject("submitted_at", OffsetDateTime.class).toInstant()),
                        rs.getBytes("request_sha256"))).optional();
    }

    public void insertApplication(UUID owner, String key, byte[] fingerprint, String version, Application submission) {
        jdbc.sql("""
                insert into loan_applications
                (id, profile_id, quote_id, idempotency_key, request_sha256, consent_version, submitted_at, status)
                values (?, ?, ?, ?, ?, ?, ?, ?)
                """).params(submission.reference(), owner, submission.quoteId(), key, fingerprint,
                version, submission.submittedAt().atOffset(ZoneOffset.UTC), submission.status()).update();
    }
}
