import java.sql.Connection;
import java.sql.DriverManager;
import java.util.LinkedHashMap;
import java.util.Map;
import org.flywaydb.core.Flyway;

class ProvisionQa05a {
    private static final String SERVER = "jdbc:postgresql://127.0.0.1:55435/";
    private static final String DATABASE = "etf_loans_device";
    private static final String OWNER = "qa05a_owner";
    private static final String RUNTIME = "qa05a_runtime";
    private static final String USER = "00000000-0000-0000-0000-000000050001";
    private static final String ASSESSMENT = "00000000-0000-0000-0000-000000050002";

    public static void main(String[] args) throws Exception {
        var ownerPassword = secret("QA05A_OWNER_PASSWORD");
        var runtimePassword = secret("QA05A_RUNTIME_PASSWORD");
        try (var admin = DriverManager.getConnection(SERVER + "postgres", OWNER, ownerPassword);
             var sql = admin.createStatement()) {
            require(admin, "current_user = 'qa05a_owner' and inet_server_port() = 55435");
            if (!exists(admin, "select 1 from pg_roles where rolname = 'qa05a_runtime'")) {
                sql.execute("create role " + RUNTIME + " login password '" + runtimePassword + "'");
            }
            if (!exists(admin, "select 1 from pg_database where datname = 'etf_loans_device'")) {
                sql.execute("create database " + DATABASE + " owner " + OWNER);
            }
            sql.execute("revoke connect on database postgres, template1 from public");
        }

        var v5 = flyway(ownerPassword, "5");
        var v6 = flyway(ownerPassword, "6");
        try (var conn = DriverManager.getConnection(SERVER + DATABASE, OWNER, ownerPassword)) {
            require(conn, "current_database() = 'etf_loans_device' and current_user = 'qa05a_owner' "
                    + "and inet_server_addr() = '127.0.0.1'::inet and inet_server_port() = 55435");
            if (v6.info().current() == null) {
                if (v5.migrate().migrationsExecuted != 5) throw new IllegalStateException("Expected a fresh V5 baseline.");
            }
            require(conn, "pg_get_userbyid((select relowner from pg_class where oid = 'public.borrower_profiles'::regclass)) = current_user");
            if (v6.info().current().getVersion().getVersion().equals("5")) {
                v5.validate();
                seed(conn);
                var before = snapshot(conn);
                if (v6.migrate().migrationsExecuted != 1 || !before.equals(snapshot(conn))) {
                    throw new IllegalStateException("V6 did not preserve the V5 synthetic baseline.");
                }
                require(conn, "(select count(*) from verification_attempts) = 0");
                System.out.println("V5 to V6 applied by owner. Seeded profile, assessment and quote and V1–V5 history preserved.");
            }
            v6.validate();
            require(conn, "(select max(version::int) from flyway_schema_history where success) = 6");
            grant(conn);
        }
        try (var runtime = DriverManager.getConnection(SERVER + DATABASE, RUNTIME, runtimePassword)) {
            require(runtime, "current_user = 'qa05a_runtime' and not has_schema_privilege(current_user, 'public', 'CREATE') "
                    + "and not (select rolsuper or rolcreatedb or rolcreaterole from pg_roles where rolname = current_user) "
                    + "and not has_database_privilege('postgres', 'CONNECT') and not has_database_privilege('template1', 'CONNECT') "
                    + "and not has_table_privilege('flyway_schema_history', 'INSERT') "
                    + "and not has_table_privilege('otp_challenges', 'DELETE') "
                    + "and has_table_privilege('verification_attempts', 'SELECT') and has_table_privilege('verification_attempts', 'INSERT') "
                    + "and has_column_privilege('verification_attempts', 'state', 'UPDATE') "
                    + "and has_column_privilege('verification_attempts', 'completed_at', 'UPDATE') "
                    + "and not has_column_privilege('verification_attempts', 'profile_id', 'UPDATE') "
                    + "and not has_table_privilege('verification_attempts', 'DELETE') "
                    + "and has_column_privilege('borrower_profiles', 'address_submitted_at', 'UPDATE') "
                    + "and not has_column_privilege('borrower_profiles', 'user_id', 'UPDATE') "
                    + "and has_table_privilege('loan_quotations', 'SELECT') and has_table_privilege('loan_quotations', 'INSERT') "
                    + "and not has_table_privilege('loan_quotations', 'UPDATE, DELETE')");
            System.out.println("Flyway V6 and scoped QA runtime privileges verified.");
        }
    }

    private static Flyway flyway(String password, String target) {
        return Flyway.configure().dataSource(SERVER + DATABASE, OWNER, password)
                .locations("classpath:db/migration", "classpath:db/borrower-local")
                .target(target).ignoreMigrationPatterns("*:pending").load();
    }

    private static void seed(Connection conn) throws Exception {
        if (exists(conn, "select 1 from users where id = '" + USER + "'")) return;
        conn.setAutoCommit(false);
        try (var sql = conn.createStatement()) {
            sql.execute("insert into users (id, mobile_number, full_name, is_active, created_at, updated_at) values ('"
                    + USER + "', '9000050000', 'QA V5 Fixture', true, now(), now())");
            sql.execute("insert into borrower_profiles values ('" + USER + "', '1990-02-13', 'SALARIED', 42000, 1000, "
                    + "'******000Z', 'qa-v5-pan', now(), 1, now(), now(), now(), 0)");
            sql.execute("""
                    insert into eligibility_assessments
                    (id, profile_id, financial_revision, idempotency_key, kind, state, consent_version,
                     consented_at, created_at, updated_at, processing_deadline, result_expires_at,
                     decision, approved_limit_paise, affordable_monthly_emi_paise, offer_reference, synthetic)
                    values ('%s', '%s', 0, 'qa-v5-assessment', 'INITIAL', 'COMPLETED', 1,
                       now(), now(), now(), now() + interval '20 seconds', now() + interval '1 day',
                       'ELIGIBLE', 1000000, 900000, '00000000-0000-0000-0000-000000050003', true)
                    """.formatted(ASSESSMENT, USER));
            sql.execute("insert into loan_quotations values ('00000000-0000-0000-0000-000000050004', '" + USER
                    + "', 0, '" + ASSESSMENT + "', 'qa-v5-quote', 1000000, 6, 'fixture', now(), now() + interval '1 hour', '{}')");
            conn.commit();
        } finally {
            if (!conn.getAutoCommit()) {
                conn.rollback();
                conn.setAutoCommit(true);
            }
        }
    }

    private static Map<String, String> snapshot(Connection conn) throws Exception {
        var snapshot = new LinkedHashMap<String, String>();
        for (var table : new String[]{"users", "user_sessions", "otp_challenges", "password_grants",
                "borrower_profiles", "eligibility_assessments", "loan_quotations", "flyway_schema_history"}) {
            var filter = table.equals("flyway_schema_history") ? " where version::int <= 5" : "";
            try (var sql = conn.createStatement(); var rows = sql.executeQuery("select md5(coalesce(string_agg(j, '' order by j), '')) "
                    + "from (select jsonb_strip_nulls(to_jsonb(t))::text j from " + table + " t" + filter + ") rows")) {
                rows.next();
                snapshot.put(table, rows.getString(1));
            }
        }
        return snapshot;
    }

    private static void grant(Connection conn) throws Exception {
        conn.setAutoCommit(false);
        try (var sql = conn.createStatement()) {
            sql.execute("revoke connect, temporary on database " + DATABASE + " from public");
            sql.execute("revoke create on schema public from public");
            sql.execute("grant connect on database " + DATABASE + " to " + RUNTIME);
            sql.execute("grant usage on schema public to " + RUNTIME);
            sql.execute("grant select, insert on users, user_sessions, otp_challenges, password_grants to " + RUNTIME);
            // Hibernate writes all mapped non-key fields when saving these entities.
            sql.execute("grant update (mobile_number, full_name, is_active, password_hash, created_at, updated_at) on users to " + RUNTIME);
            sql.execute("grant update (user_id, token_hash, device_info, ip_address, created_at, last_used_at, expires_at, revoked_at) "
                    + "on user_sessions to " + RUNTIME);
            sql.execute("grant update (mobile_number, otp_hash, expires_at, attempt_count, max_attempts, created_at, consumed_at, "
                    + "request_ip, delivery_provider, purpose, credential_fingerprint) on otp_challenges to " + RUNTIME);
            sql.execute("grant update (mobile_number, purpose, credential_fingerprint, expires_at, consumed_at) on password_grants to " + RUNTIME);
            sql.execute("grant select, insert on borrower_profiles, eligibility_assessments, loan_quotations, verification_attempts to " + RUNTIME);
            sql.execute("grant update (date_of_birth, employment, monthly_income, external_emi, masked_pan, pan_provider_reference, "
                    + "pan_verified_at, pan_consent_version, pan_consented_at, created_at, updated_at, financial_revision, "
                    + "address_street, address_city, address_state, address_pin, address_housing, employer_name, employment_role, "
                    + "address_submitted_at) on borrower_profiles to " + RUNTIME);
            sql.execute("grant update (state, updated_at, result_expires_at, decision, score_metadata, approved_limit_paise, "
                    + "affordable_monthly_emi_paise, offer_reference) on eligibility_assessments to " + RUNTIME);
            sql.execute("grant update (state, completed_at) on verification_attempts to " + RUNTIME);
            conn.commit();
        }
    }

    private static boolean exists(Connection conn, String query) throws Exception {
        try (var sql = conn.createStatement(); var rows = sql.executeQuery(query)) { return rows.next(); }
    }

    private static void require(Connection conn, String predicate) throws Exception {
        try (var sql = conn.createStatement(); var rows = sql.executeQuery("select " + predicate)) {
            if (!rows.next() || !rows.getBoolean(1)) throw new IllegalStateException("QA database scope or privilege check failed.");
        }
    }

    private static String secret(String name) {
        var value = System.getenv(name);
        if (value == null || !value.matches("[a-f0-9]{32}")) throw new IllegalStateException("QA credentials are unavailable.");
        return value;
    }
}
