package com.etfloans.backend;

import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import java.util.UUID;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;

@EnabledIfEnvironmentVariable(named = "ETF_CF05A_VERIFY", matches = "true")
class Cf05aPostgresTests {
    private static final String URL = "jdbc:postgresql://127.0.0.1:55450/etf_cf05a_fixture";
    static final UUID BORROWER = UUID.fromString("cf05a000-0000-4000-8000-000000000001");
    static final UUID APPLICATION = UUID.fromString("cf05a000-0000-4000-8000-000000000002");
    static final UUID TEST_APPLICATION = UUID.fromString("cf05a000-0000-4000-8000-000000000003");

    @Test
    void upgradesV9AndProtectsOwnershipSingleClaimAndReversal() throws Exception {
        var source = new DriverManagerDataSource(URL, "cf05a_admin", System.getenv("CF05A_ADMIN_PASSWORD"));
        var jdbc = new JdbcTemplate(source);
        assertEquals("etf_cf05a_fixture", jdbc.queryForObject("select current_database()", String.class));
        assertNull(jdbc.queryForObject("select to_regclass('public.flyway_schema_history')", String.class));
        assertEquals(9, migration(source, false).migrate().migrationsExecuted);
        borrower(jdbc, BORROWER, "9100000011");
        UUID other = UUID.randomUUID();
        borrower(jdbc, other, "9100000012");
        application(jdbc, BORROWER, APPLICATION, "live-fixture");
        // A second application for the same borrower cannot have a simultaneous V8 reservation.
        application(jdbc, other, TEST_APPLICATION, "integrity-fixture");
        assertEquals(1, migration(source, true).migrate().migrationsExecuted);
        migration(source, true).validate();
        assertEquals(2, jdbc.queryForObject("select count(*) from loan_applications", Integer.class));
        jdbc.update("insert into cashfree_sandbox_beneficiaries(profile_id,beneficiary_id,fixture_key) values (?,?,'bank_success')",
                other, "INTEGRITYFIXTURE");
        var authorize = """
                insert into cashfree_sandbox_disbursements(application_id,profile_id,beneficiary_id,transfer_id,amount_paise,state)
                values (?,?,'INTEGRITYFIXTURE','INTEGRITYTRANSFER',?,'authorized')
                """;
        assertThrows(DataAccessException.class, () -> jdbc.update(authorize, APPLICATION, other, 100));
        assertThrows(DataAccessException.class, () -> jdbc.update(authorize, TEST_APPLICATION, other, 99));
        assertEquals(1, jdbc.update(authorize, TEST_APPLICATION, other, 100));
        assertThrows(DataAccessException.class, () -> jdbc.update(authorize, TEST_APPLICATION, other, 100));
        var barrier = new CyclicBarrier(2);
        var pool = Executors.newFixedThreadPool(2);
        try {
            var first = pool.submit(() -> claim(jdbc, barrier));
            var second = pool.submit(() -> claim(new JdbcTemplate(source), barrier));
            assertEquals(1, first.get(8, TimeUnit.SECONDS) + second.get(8, TimeUnit.SECONDS));
        } finally {
            pool.shutdownNow();
        }
        assertEquals("submitting", new JdbcTemplate(source).queryForObject(
                "select state from cashfree_sandbox_disbursements where application_id = ?", String.class, TEST_APPLICATION));
        var activate = "insert into synthetic_loans values (?, ?, ?, now())";
        UUID loan = UUID.randomUUID();
        assertThrows(DataAccessException.class, () -> jdbc.update(activate, loan, other, TEST_APPLICATION));
        assertThrows(DataAccessException.class, () -> jdbc.update("delete from loan_reservations where application_id=?", TEST_APPLICATION));
        assertThrows(DataAccessException.class, () -> jdbc.update("update cashfree_sandbox_disbursements set state='confirmed'"));
        jdbc.update("update cashfree_sandbox_disbursements set state='confirmed', cf_transfer_id='fixture', provider_status='SUCCESS', provider_status_code='COMPLETED'");
        assertEquals(1, jdbc.update(activate, loan, other, TEST_APPLICATION));
        assertThrows(DataAccessException.class, () -> jdbc.update(activate, UUID.randomUUID(), other, TEST_APPLICATION));
        jdbc.update("update cashfree_sandbox_disbursements set state='reversed', provider_status='REVERSED'");
        assertEquals(1, jdbc.queryForObject("select count(*) from synthetic_loans where id=?", Integer.class, loan));
        jdbc.update("insert into loan_installments values (?,1,current_date+30,100,10,110)", loan);
        assertThrows(DataAccessException.class, () -> jdbc.queryForObject(
                "select be08_start_payment(?, ?, 1::smallint, ?, 'succeeded')", UUID.class, other, loan, UUID.randomUUID()));
    }

    private static int claim(JdbcTemplate jdbc, CyclicBarrier barrier) throws Exception {
        barrier.await(5, TimeUnit.SECONDS);
        return jdbc.update("update cashfree_sandbox_disbursements set state='submitting' where application_id=? and state='authorized'",
                TEST_APPLICATION);
    }

    private static Flyway migration(DriverManagerDataSource source, boolean includeV10) {
        var paths = new java.util.ArrayList<>(java.util.List.of("classpath:db/migration", "classpath:db/borrower-local",
                "classpath:db/loan-acceptance-local", "classpath:db/loan-servicing-local", "classpath:db/loan-payments-local"));
        if (includeV10) paths.add("classpath:db/payouts-sandbox-local");
        return Flyway.configure().dataSource(source).locations(paths.toArray(String[]::new)).load();
    }

    private static void borrower(JdbcTemplate jdbc, UUID owner, String mobile) {
        jdbc.update("insert into users(id,mobile_number,full_name,is_active,created_at,updated_at) values (?,?,'Fixture',true,now(),now())",
                owner, mobile);
        jdbc.update("""
                insert into borrower_profiles(user_id,date_of_birth,employment,monthly_income,external_emi,masked_pan,
                    pan_provider_reference,pan_verified_at,pan_consent_version,pan_consented_at,created_at,updated_at)
                values (?,date '1990-01-01','SALARIED',10000,0,'******123A','fixture',now(),1,now(),now(),now())
                """, owner);
    }

    private static void application(JdbcTemplate jdbc, UUID owner, UUID application, String key) {
        UUID assessment = UUID.randomUUID();
        UUID quote = UUID.randomUUID();
        jdbc.update("""
                insert into eligibility_assessments(id,profile_id,financial_revision,idempotency_key,kind,state,
                  consent_version,consented_at,created_at,updated_at,processing_deadline,synthetic)
                values (?,?,0,'fixture','INITIAL','FAILED',1,now(),now(),now(),now(),true)
                """, assessment, owner);
        jdbc.update("""
                insert into loan_quotations values (?,?,0,?,'fixture',100,1,'fixture',now(),now()+interval '1 hour',
                  jsonb_build_object('principalPaise',100,'months',1,'totalRepaymentPaise',110,'interestPaise',10,
                  'netProceedsPaise',100,'firstDueDate',current_date+30,'schedule',jsonb_build_array(jsonb_build_object(
                  'number',1,'dueDate',current_date+30,'amountPaise',110,'principalPaise',100,'interestPaise',10))))
                """, quote, owner, assessment);
        jdbc.update("""
                insert into loan_quote_documents values (?,'fixture',now(),0, 'fixture'::bytea,sha256('fixture'::bytea),
                    'fixture'::bytea,sha256('fixture'::bytea))
                """, quote);
        jdbc.update("insert into loan_applications values (?,?,?,?,sha256('fixture'::bytea),'fixture',now(),'submitted')",
                application, owner, quote, key);
        jdbc.update("insert into loan_reservations values (?,?)", owner, application);
    }
}
