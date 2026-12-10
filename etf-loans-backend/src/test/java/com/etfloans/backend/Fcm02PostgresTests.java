package com.etfloans.backend;

import com.etfloans.backend.repository.LoanAcceptanceRepository;
import com.etfloans.backend.service.FirebasePushDelivery;
import com.etfloans.backend.service.PushDeliveryWorker;
import com.etfloans.backend.service.PushDeviceService;
import com.etfloans.backend.service.PushTokenCipher;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.server.ResponseStatusException;

import java.security.SecureRandom;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.SQLException;
import java.time.LocalDateTime;
import java.util.Base64;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;

import static com.etfloans.backend.service.FirebasePushDelivery.Result.*;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.*;

@EnabledIfEnvironmentVariable(named = "ETF_FCM02_VERIFY", matches = "true")
class Fcm02PostgresTests {
    private static final String SERVER = "jdbc:postgresql://127.0.0.1:55451/";
    private static final String DATABASE = "etf_cf05a_fixture";
    private static final UUID EXISTING_BORROWER = UUID.fromString("fc020000-0000-4000-8000-000000000001");
    private static final UUID EXISTING_NOTICE = UUID.fromString("fc020000-0000-4000-8000-000000000002");
    private static final PushTokenCipher CIPHER = new PushTokenCipher(randomKey(), randomKey());
    private static final AtomicLong phone = new AtomicLong();
    private static JdbcTemplate admin;
    private static JdbcTemplate runtime;
    private static TransactionTemplate transactions;
    private static PushDeviceService devices;

    @BeforeAll
    static void prepareDatabase() throws Exception {
        String ownerPassword = password("FCM02_OWNER_PASSWORD");
        String runtimePassword = password("FCM02_RUNTIME_PASSWORD");
        var bootstrap = new JdbcTemplate(new DriverManagerDataSource(SERVER + "postgres", "fcm02_owner", ownerPassword));
        if (bootstrap.queryForObject("select inet_server_port()", Integer.class) != 55451) {
            throw new IllegalStateException("The dedicated disposable fixture is required");
        }
        if (!Boolean.TRUE.equals(bootstrap.queryForObject(
                "select exists(select from pg_database where datname='etf_cf05a_fixture')", Boolean.class))) {
            bootstrap.execute("create database etf_cf05a_fixture");
        }
        if (!Boolean.TRUE.equals(bootstrap.queryForObject(
                "select exists(select from pg_roles where rolname='fcm02_runtime')", Boolean.class))) {
            try (var connection = bootstrap.getDataSource().getConnection();
                 var statement = connection.createStatement()) {
                statement.execute("create role fcm02_runtime login password '" + runtimePassword + "'");
            } catch (SQLException failure) {
                throw new IllegalStateException("Could not create the disposable fixture runtime role");
            }
        }
        if (!Boolean.TRUE.equals(bootstrap.queryForObject(
                "select exists(select from pg_roles where rolname='borrower_dev_operator')", Boolean.class))) {
            // V10's unchanged grants require this role. The FCM fixture has no payout operator login.
            bootstrap.execute("create role borrower_dev_operator nologin");
        }
        var ownerSource = new DriverManagerDataSource(SERVER + DATABASE, "fcm02_owner", ownerPassword);
        admin = new JdbcTemplate(ownerSource);
        assertEquals(DATABASE, admin.queryForObject("select current_database()", String.class));
        if (admin.queryForObject("select to_regclass('flyway_schema_history')", String.class) == null) {
            assertEquals(9, flyway(ownerSource, "9").migrate().migrationsExecuted);
            admin.update("""
                    insert into users(id,mobile_number,full_name,is_active,created_at,updated_at)
                    values (?,'9190000001','Existing fixture',true,now(),now())
                    """, EXISTING_BORROWER);
            admin.update("""
                    insert into borrower_notifications(id,user_id,kind,source_id,created_at)
                    values (?,?,'payment_pending',?,now())
                    """, EXISTING_NOTICE, EXISTING_BORROWER, EXISTING_NOTICE);
        }
        int version = admin.queryForObject("select max(version::integer) from flyway_schema_history where success", Integer.class);
        if (version == 9) assertEquals(1, flyway(ownerSource, "10").migrate().migrationsExecuted);
        if (version < 11) assertEquals(1, flyway(ownerSource, "11").migrate().migrationsExecuted);
        flyway(ownerSource, "11").validate();
        admin.execute(Files.readString(Path.of("../tools/fcm02-runtime-grants.sql")));
        phone.set(admin.queryForObject("select max(mobile_number::bigint) from users", Long.class));
        DriverManagerDataSource runtimeSource = new DriverManagerDataSource(SERVER + DATABASE, "fcm02_runtime", runtimePassword);
        runtime = new JdbcTemplate(runtimeSource);
        transactions = new TransactionTemplate(new DataSourceTransactionManager(runtimeSource));
        devices = new PushDeviceService(runtime, CIPHER);
    }

    @Test
    void validatesAllElevenMigrationsAndPreservesV9Records() {
        assertEquals(11, admin.queryForObject("select count(*) from flyway_schema_history where success", Integer.class));
        assertEquals("11", admin.queryForObject("select version from flyway_schema_history order by installed_rank desc limit 1", String.class));
        assertEquals("payment_pending", admin.queryForObject(
                "select kind from borrower_notifications where id=? and user_id=?", String.class, EXISTING_NOTICE, EXISTING_BORROWER));
        var payments = new LoanAcceptanceRepository(JdbcClient.create(runtime));
        assertDoesNotThrow(payments::requirePushFixture);
        assertThrows(IllegalStateException.class, () -> payments.requirePaymentsDatabase(55451));
    }

    @Test
    void encryptsAndBindsRegistrationToTheExactSessionAndGeneration() {
        var borrower = borrower();
        var other = borrower();
        var alternateSession = session(borrower.owner());
        String token = token();
        UUID generation = register(borrower, token, null);
        assertEquals(generation, register(borrower, token, null));
        assertNull(devices.generation(borrower.owner(), alternateSession));
        assertNull(devices.generation(other.owner(), borrower.session()));
        assertEquals(401, assertThrows(ResponseStatusException.class,
                () -> register(new Borrower(other.owner(), borrower.session()), token(), null)).getStatusCode().value());
        assertEquals(409, assertThrows(ResponseStatusException.class,
                () -> register(other, token, null)).getStatusCode().value());

        byte[] encrypted = admin.queryForObject(
                "select token_ciphertext from borrower_push_devices where session_id=?", byte[].class, borrower.session());
        assertNotEquals(token, new String(encrypted, java.nio.charset.StandardCharsets.UTF_8));
        assertEquals(token, CIPHER.decrypt(encrypted, (short) 1, borrower.session(), generation));
        assertThrows(IllegalStateException.class, () -> CIPHER.decrypt(encrypted, (short) 1, other.session(), generation));
        encrypted[encrypted.length - 1] ^= 1;
        assertThrows(IllegalStateException.class, () -> CIPHER.decrypt(encrypted, (short) 1, borrower.session(), generation));

        UUID replacement = register(borrower, token(), generation);
        assertNotEquals(generation, replacement);
        assertEquals(409, assertThrows(ResponseStatusException.class, () -> register(borrower, token(), generation)).getStatusCode().value());
        transactions.executeWithoutResult(tx -> devices.deregister(borrower.owner(), borrower.session(), generation));
        assertEquals(replacement, devices.generation(borrower.owner(), borrower.session()));
        transactions.executeWithoutResult(tx -> devices.deregister(borrower.owner(), borrower.session(), replacement));
        assertNull(devices.generation(borrower.owner(), borrower.session()));
    }

    @Test
    void sessionRevocationAndExpiryPreventRouting() {
        var revoked = borrower();
        var expired = borrower();
        String revokedToken = token();
        register(revoked, revokedToken, null);
        String expiredToken = token();
        register(expired, expiredToken, null);
        runtime.update("update user_sessions set revoked_at=? where session_id=?", LocalDateTime.now(), revoked.session());
        admin.update("update user_sessions set expires_at=? where session_id=?", LocalDateTime.now().minusMinutes(1), expired.session());
        notice(revoked);
        notice(expired);
        var sender = sender(ACCEPTED);
        worker(sender).poll();
        verify(sender, never()).sendInboxAlert(revokedToken);
        verify(sender, never()).sendInboxAlert(expiredToken);
        assertNull(devices.generation(revoked.owner(), revoked.session()));
        assertNull(devices.generation(expired.owner(), expired.session()));
        assertEquals(401, assertThrows(ResponseStatusException.class,
                () -> register(revoked, revokedToken, null)).getStatusCode().value());
        assertNotNull(register(borrower(), revokedToken, null));
    }

    @Test
    void concurrentWorkersClaimOnceAndInvalidResponseCannotDeleteReplacement() throws Exception {
        var borrower = borrower();
        String oldToken = token();
        UUID generation = register(borrower, oldToken, null);
        UUID notice = notice(borrower);
        var sender = sender(ACCEPTED);
        var sending = new CountDownLatch(1);
        var allowResponse = new CountDownLatch(1);
        when(sender.sendInboxAlert(oldToken)).thenAnswer(call -> {
            sending.countDown();
            assertTrue(allowResponse.await(10, TimeUnit.SECONDS));
            return new FirebasePushDelivery.Attempt(UNREGISTERED, 0);
        });
        var pool = Executors.newSingleThreadExecutor();
        try {
            var first = pool.submit(() -> worker(sender).poll());
            assertTrue(sending.await(10, TimeUnit.SECONDS));
            worker(sender).poll();
            verify(sender, times(1)).sendInboxAlert(oldToken);
            UUID replacement = register(borrower, token(), generation);
            allowResponse.countDown();
            first.get(10, TimeUnit.SECONDS);
            assertEquals(replacement, devices.generation(borrower.owner(), borrower.session()));
            assertEquals(1, admin.queryForObject(
                    "select attempt_count from borrower_push_deliveries where notification_id=?", Integer.class, notice));
        } finally {
            allowResponse.countDown();
            pool.shutdownNow();
            cleanup(borrower);
        }
    }

    @Test
    void explicitRejectionsBackOffAndCapRetriesAndAmbiguousClaimsExpire() {
        var borrower = borrower();
        String token = token();
        register(borrower, token, null);
        UUID notice = notice(borrower);
        var sender = sender(RETRYABLE);
        var delivery = worker(sender);
        delivery.poll();
        assertEquals("pending", status(notice));
        assertTrue(admin.queryForObject("""
                select next_attempt_at > now()+interval '100 seconds'
                from borrower_push_deliveries where notification_id=?
                """, Boolean.class, notice));
        delivery.poll();
        verify(sender, times(1)).sendInboxAlert(token);
        for (int i = 0; i < 2; i++) {
            admin.update("update borrower_push_deliveries set next_attempt_at=now() where notification_id=?", notice);
            delivery.poll();
        }
        assertEquals("discarded", status(notice));
        delivery.poll();
        verify(sender, times(3)).sendInboxAlert(token);
        UUID crashed = notice(borrower);
        admin.update("""
                insert into borrower_push_deliveries(notification_id,device_id,registration_generation,state,attempt_count,lease_until)
                select ?,id,generation,'sending',1,now()-interval '1 minute' from borrower_push_devices where session_id=?
                """, crashed, borrower.session());
        delivery.poll();
        assertEquals("discarded", status(crashed));
        verify(sender, times(3)).sendInboxAlert(token);
        UUID invalid = notice(borrower);
        when(sender.sendInboxAlert(token)).thenReturn(new FirebasePushDelivery.Attempt(UNREGISTERED, 0));
        delivery.poll();
        assertNull(devices.generation(borrower.owner(), borrower.session()));
        assertNull(status(invalid));
    }

    @Test
    void onlyCommittedFinancialEventsDispatchAndProviderFailureDoesNotAffectSettlement() throws Exception {
        var borrower = borrower();
        String token = token();
        register(borrower, token, null);
        var sender = sender(ACCEPTED);
        when(sender.sendInboxAlert(token)).thenThrow(new IllegalStateException("mock provider unavailable"));
        var delivery = worker(sender);
        var pool = Executors.newSingleThreadExecutor();
        UUID loan = UUID.randomUUID();
        UUID application = UUID.randomUUID();
        var ownerTx = new TransactionTemplate(new DataSourceTransactionManager(admin.getDataSource()));
        try {
            ownerTx.executeWithoutResult(tx -> {
                createLoan(borrower, application, loan);
                try {
                    pool.submit(delivery::poll).get(10, TimeUnit.SECONDS);
                } catch (Exception failure) {
                    throw new AssertionError(failure);
                }
                verify(sender, never()).sendInboxAlert(token);
            });
            delivery.poll();
            verify(sender, times(2)).sendInboxAlert(token);
            var paymentKey = UUID.randomUUID();
            UUID payment = settle(borrower, loan, paymentKey);
            assertEquals(payment, settle(borrower, loan, paymentKey));
            delivery.poll();
            assertEquals("succeeded", admin.queryForObject(
                    "select status from synthetic_payment_attempts where id=?", String.class, payment));
            assertEquals(List.of("loan_closed", "loan_disbursed", "loan_submitted", "payment_succeeded"), admin.queryForList(
                    "select kind from borrower_notifications where user_id=? order by kind", String.class, borrower.owner()));
            verify(sender, times(4)).sendInboxAlert(token);
            delivery.poll();
            verify(sender, times(4)).sendInboxAlert(token);

            var rolledBack = borrower();
            ownerTx.executeWithoutResult(tx -> {
                createLoan(rolledBack, UUID.randomUUID(), UUID.randomUUID());
                tx.setRollbackOnly();
            });
            assertEquals(0, admin.queryForObject("select count(*) from borrower_notifications where user_id=?", Integer.class, rolledBack.owner()));
        } finally {
            pool.shutdownNow();
            cleanup(borrower);
        }
    }

    @Test
    void remindersAreDeduplicatedAndExcludeSettledInstallments() {
        var due = borrower();
        var paid = borrower();
        UUID dueLoan = UUID.randomUUID();
        UUID paidLoan = UUID.randomUUID();
        createLoan(due, UUID.randomUUID(), dueLoan);
        createLoan(paid, UUID.randomUUID(), paidLoan);
        settle(paid, paidLoan, UUID.randomUUID());
        runtime.queryForObject("select fcm11_generate_emi_reminders(0)", Integer.class);
        runtime.queryForObject("select fcm11_generate_emi_reminders(0)", Integer.class);
        assertEquals(1, admin.queryForObject("""
                select count(*) from borrower_notifications where kind='emi_reminder' and user_id=?
                """, Integer.class, due.owner()));
        assertEquals(0, admin.queryForObject("""
                select count(*) from borrower_notifications where kind='emi_reminder' and user_id=?
                """, Integer.class, paid.owner()));
    }

    private static Flyway flyway(DriverManagerDataSource source, String target) {
        return Flyway.configure().dataSource(source).target(target).locations("classpath:db/migration", "classpath:db/borrower-local",
                "classpath:db/loan-acceptance-local", "classpath:db/loan-servicing-local", "classpath:db/loan-payments-local",
                "classpath:db/payouts-sandbox-local", "classpath:db/push-notifications-local").load();
    }

    private static record Borrower(UUID owner, UUID session) {}

    private static Borrower borrower() {
        UUID owner = UUID.randomUUID();
        admin.update("""
                insert into users(id,mobile_number,full_name,is_active,created_at,updated_at)
                values (?,?,'FCM fixture',true,now(),now())
                """, owner, Long.toString(phone.incrementAndGet()));
        return new Borrower(owner, session(owner));
    }

    private static UUID session(UUID owner) {
        UUID session = UUID.randomUUID();
        admin.update("""
                insert into user_sessions(session_id,user_id,token_hash,created_at,expires_at)
                values (?,?,?,?,?)
                """, session, owner, session.toString(), LocalDateTime.now(), LocalDateTime.now().plusHours(2));
        return session;
    }

    private static UUID register(Borrower borrower, String token, UUID generation) {
        return transactions.execute(tx -> devices.register(borrower.owner(), borrower.session(), token, generation));
    }

    private static UUID notice(Borrower borrower) {
        return admin.queryForObject("""
                insert into borrower_notifications(user_id,kind,source_id,created_at)
                values (?,'payment_pending',gen_random_uuid(),clock_timestamp()) returning id
                """, UUID.class, borrower.owner());
    }

    private static String status(UUID notice) {
        return admin.queryForList("select state from borrower_push_deliveries where notification_id=?", String.class, notice)
                .stream().findFirst().orElse(null);
    }

    private static void cleanup(Borrower borrower) {
        admin.update("update user_sessions set revoked_at=? where session_id=?", LocalDateTime.now(), borrower.session());
    }

    private static FirebasePushDelivery sender(FirebasePushDelivery.Result outcome) {
        var sender = mock(FirebasePushDelivery.class);
        when(sender.enabled()).thenReturn(true);
        when(sender.sendInboxAlert(anyString())).thenReturn(new FirebasePushDelivery.Attempt(outcome, 120));
        return sender;
    }

    private static PushDeliveryWorker worker(FirebasePushDelivery sender) {
        return new PushDeliveryWorker(runtime, CIPHER, sender, -1);
    }

    private static void createLoan(Borrower borrower, UUID application, UUID loan) {
        UUID owner = borrower.owner();
        UUID assessment = UUID.randomUUID();
        UUID quote = UUID.randomUUID();
        admin.update("""
                insert into borrower_profiles(user_id,date_of_birth,employment,monthly_income,external_emi,masked_pan,
                    pan_provider_reference,pan_verified_at,pan_consent_version,pan_consented_at,created_at,updated_at)
                values (?,date '1990-01-01','SALARIED',10000,0,'******123A','fixture',now(),1,now(),now(),now())
                """, owner);
        admin.update("""
                insert into eligibility_assessments(id,profile_id,financial_revision,idempotency_key,kind,state,
                    consent_version,consented_at,created_at,updated_at,processing_deadline,synthetic)
                values (?,?,0,'fixture','INITIAL','FAILED',1,now(),now(),now(),now(),true)
                """, assessment, owner);
        admin.update("""
                insert into loan_quotations values (?,?,0,?,'fixture',100,1,'fixture',now(),now()+interval '1 hour',
                    jsonb_build_object('principalPaise',100,'months',1,'totalRepaymentPaise',110,'interestPaise',10,
                    'netProceedsPaise',100,'firstDueDate',current_date,'schedule',jsonb_build_array(jsonb_build_object(
                    'number',1,'dueDate',current_date,'amountPaise',110,'principalPaise',100,'interestPaise',10))))
                """, quote, owner, assessment);
        admin.update("""
                insert into loan_quote_documents values (?,'fixture',now(),0,'fixture'::bytea,sha256('fixture'::bytea),
                    'fixture'::bytea,sha256('fixture'::bytea))
                """, quote);
        admin.update("insert into loan_applications values (?,?,?,'fixture',sha256('fixture'::bytea),'fixture',now(),'submitted')",
                application, owner, quote);
        admin.update("insert into loan_reservations values (?,?)", owner, application);
        admin.update("insert into synthetic_loans values (?,?,?,now())", loan, owner, application);
        admin.update("insert into loan_installments values (?,1,(now() at time zone 'Asia/Kolkata')::date,100,10,110)", loan);
    }

    private static UUID settle(Borrower borrower, UUID loan, UUID key) {
        return runtime.queryForObject("select be08_start_payment(?, ?, 1::smallint, ?, 'succeeded')",
                UUID.class, borrower.owner(), loan, key);
    }

    private static String token() {
        return "mock:" + UUID.randomUUID();
    }

    private static String randomKey() {
        byte[] bytes = new byte[32];
        new SecureRandom().nextBytes(bytes);
        return Base64.getEncoder().encodeToString(bytes);
    }

    private static String password(String name) {
        String value = System.getenv(name);
        if (value == null || !value.matches("[a-f0-9]{64}")) throw new IllegalStateException("Disposable database login is missing");
        return value;
    }
}
