package com.etfloans.backend.repository;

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

    public void requireIsolatedDatabase() {
        boolean isolated = jdbc.sql("""
                select current_database() = 'etf_be06'
                    and current_user = 'be06_runtime'
                    and inet_server_addr() = '127.0.0.1'::inet
                    and inet_server_port() = 55437
                    and to_regclass('public.loan_quote_documents') is not null
                    and to_regclass('public.loan_applications') is not null
                """).query(Boolean.class).single();
        if (!isolated) throw new IllegalStateException("Synthetic acceptance requires the isolated BE-06 V7 database");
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

    public void insertDocuments(UUID quote, Instant now, Artifact documents) {
        jdbc.sql("""
                insert into loan_quote_documents
                (quote_id, policy_version, created_at, apr_percent, kfs_pdf, kfs_sha256, agreement_pdf, agreement_sha256)
                values (?, ?, ?, ?, ?, ?, ?, ?)
                """).params(quote, documents.version(), now.atOffset(ZoneOffset.UTC), documents.apr(),
                documents.kfs(), documents.kfsHash(), documents.agreement(), documents.agreementHash()).update();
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
