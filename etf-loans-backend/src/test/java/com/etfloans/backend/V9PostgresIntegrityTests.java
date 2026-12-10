package com.etfloans.backend;

import com.etfloans.backend.repository.LoanAcceptanceRepository;
import com.etfloans.backend.repository.LoanAcceptanceRepository.Artifact;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import java.math.BigDecimal;
import java.security.MessageDigest;
import java.sql.SQLException;
import java.time.Instant;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;

@EnabledIfEnvironmentVariable(named = "ETF_BE09_POSTGRES_URL", matches = ".+")
class V9PostgresIntegrityTests {
    private static JdbcTemplate jdbc;
    private static LoanAcceptanceRepository documents;

    @BeforeAll
    static void migrateEmptySuite() {
        String url = System.getenv("ETF_BE09_POSTGRES_URL");
        assertTrue(Set.of("jdbc:postgresql://127.0.0.1:55449/etf_be09_suite",
                "jdbc:postgresql://127.0.0.1:5432/etf_be09_suite").contains(url));
        var source = new DriverManagerDataSource(url, System.getenv("SPRING_DATASOURCE_USERNAME"),
                System.getenv("SPRING_DATASOURCE_PASSWORD"));
        jdbc = new JdbcTemplate(source);
        assertEquals("etf_be09_suite", jdbc.queryForObject("select current_database()", String.class));
        assertNull(jdbc.queryForObject("select to_regclass('public.flyway_schema_history')", String.class));
        var flyway = Flyway.configure().dataSource(source).locations("classpath:db/migration", "classpath:db/borrower-local",
                "classpath:db/loan-acceptance-local", "classpath:db/loan-servicing-local", "classpath:db/loan-payments-local").load();
        assertEquals(9, flyway.migrate().migrationsExecuted);
        flyway.validate();
        documents = new LoanAcceptanceRepository(JdbcClient.create(source));
    }

    @Test
    void documentsAreOwnerScopedAndConcurrentPreparationKeepsOneArtifact() throws Exception {
        UUID owner = borrower("9100000097");
        UUID other = borrower("9100000098");
        UUID quote = quote(owner);
        assertFalse(documents.insertDocuments(other, quote, Instant.now(), artifact((byte) 1)));
        assertTrue(documents.documents(other, quote).isEmpty());

        var outcomes = race(() -> documents.insertDocuments(owner, quote, Instant.now(), artifact((byte) 1)),
                () -> documents.insertDocuments(owner, quote, Instant.now(), artifact((byte) 2)));
        assertEquals(Set.of(true, false), outcomes);
        byte value = documents.documents(owner, quote).orElseThrow().kfs()[0];
        assertTrue(value == 1 || value == 2);
        assertTrue(documents.documents(other, quote).isEmpty());
    }

    @Test
    void settlementRejectsOtherOwnersAndReplaysAndClosesExactlyOnce() throws Exception {
        UUID owner = borrower("9100000095");
        UUID other = borrower("9100000096");
        UUID quote = quote(owner);
        assertTrue(documents.insertDocuments(owner, quote, Instant.now(), artifact((byte) 1)));
        UUID application = UUID.randomUUID();
        jdbc.update("""
                insert into loan_applications values (?, ?, ?, 'test-key', sha256('fixture'::bytea), 'test', now(), 'submitted')
                """, application, owner, quote);
        jdbc.update("insert into loan_reservations values (?, ?)", owner, application);
        UUID loan = UUID.randomUUID();
        jdbc.update("insert into synthetic_loans values (?, ?, ?, now())", loan, owner, application);
        jdbc.update("insert into loan_installments values (?, 1, current_date, 10000, 500, 10500)", loan);

        UUID key = UUID.randomUUID();
        assertEquals("P0002", sqlState(() -> start(other, loan, key, "pending")));
        UUID payment = start(owner, loan, key, "pending");
        assertEquals(payment, start(owner, loan, key, "pending"));
        assertEquals("P0001", sqlState(() -> start(owner, loan, key, "failed")));
        assertEquals("P0002", sqlState(() -> resolve(other, payment)));
        assertEquals(1L, count("select count(*) from loan_reservations where application_id = ?", application));
        assertEquals(0L, count("select count(*) from synthetic_payment_attempts where loan_id = ? and status = 'succeeded'", loan));

        assertEquals(Set.of(payment), race(() -> resolve(owner, payment), () -> resolve(owner, payment)));
        assertEquals(payment, start(owner, loan, key, "pending"));
        assertEquals(1L, count("select count(*) from synthetic_payment_attempts where loan_id = ? and status = 'succeeded'", loan));
        assertEquals(1L, count("select count(*) from synthetic_loan_closures where final_payment_id = ?", payment));
        assertEquals(1L, count("select count(*) from borrower_notifications where source_id = ? and kind = 'payment_succeeded'", payment));
        assertEquals(0L, count("select count(*) from loan_reservations where application_id = ?", application));
    }

    private static UUID borrower(String mobile) {
        UUID owner = UUID.randomUUID();
        jdbc.update("insert into users(id, mobile_number, full_name, is_active, created_at, updated_at) values (?, ?, 'Fixture', true, now(), now())",
                owner, mobile);
        jdbc.update("""
                insert into borrower_profiles(user_id,date_of_birth,employment,monthly_income,external_emi,
                    masked_pan,pan_provider_reference,pan_verified_at,pan_consent_version,pan_consented_at,created_at,updated_at)
                values (?, date '1990-01-01','SALARIED',10000,0,'******123A','fixture',now(),1,now(),now(),now())
                """, owner);
        return owner;
    }

    private static UUID quote(UUID owner) {
        UUID assessment = UUID.randomUUID();
        jdbc.update("""
                insert into eligibility_assessments(id,profile_id,financial_revision,idempotency_key,kind,state,
                    consent_version,consented_at,created_at,updated_at,processing_deadline,synthetic)
                values (?, ?, 0,'test','INITIAL','FAILED',1,now(),now(),now(),now(),true)
                """, assessment, owner);
        UUID quote = UUID.randomUUID();
        jdbc.update("""
                insert into loan_quotations values (?, ?, 0, ?, 'test', 10000, 1, 'test', now(), now() + interval '1 hour', '{}'::jsonb)
                """, quote, owner, assessment);
        return quote;
    }

    private static Artifact artifact(byte value) throws Exception {
        byte[] bytes = {value};
        byte[] hash = MessageDigest.getInstance("SHA-256").digest(bytes);
        return new Artifact("test", BigDecimal.ZERO, bytes, hash, bytes, hash);
    }

    private static UUID start(UUID owner, UUID loan, UUID key, String state) {
        return jdbc.queryForObject("select be08_start_payment(?, ?, 1::smallint, ?, ?)", UUID.class, owner, loan, key, state);
    }

    private static UUID resolve(UUID owner, UUID payment) {
        return jdbc.queryForObject("select be08_resolve_payment(?, ?, 'succeeded')", UUID.class, owner, payment);
    }

    private static long count(String sql, UUID id) {
        return jdbc.queryForObject(sql, Long.class, id);
    }

    private static String sqlState(Runnable action) {
        return ((SQLException) assertThrows(DataAccessException.class, action::run).getMostSpecificCause()).getSQLState();
    }

    private static <T> Set<T> race(Callable<T> first, Callable<T> second) throws Exception {
        var ready = new CyclicBarrier(2);
        var pool = Executors.newFixedThreadPool(2);
        try {
            var a = pool.submit(() -> { ready.await(5, TimeUnit.SECONDS); return first.call(); });
            var b = pool.submit(() -> { ready.await(5, TimeUnit.SECONDS); return second.call(); });
            return Set.copyOf(java.util.List.of(a.get(10, TimeUnit.SECONDS), b.get(10, TimeUnit.SECONDS)));
        } finally {
            pool.shutdownNow();
        }
    }
}
