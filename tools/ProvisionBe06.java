import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.DriverManager;
import java.util.LinkedHashMap;
import java.util.Map;
import org.flywaydb.core.Flyway;

class ProvisionBe06 {
    private static final String BASELINE = "classpath:db/borrower-local";
    private static final String ROOT = "classpath:db/migration";
    private static final String ACCEPTANCE = "classpath:db/loan-acceptance-local";
    private static final String SERVICING = "classpath:db/loan-servicing-local";
    private static final String SEED = "00000000-0000-0000-0000-000000060001";
    private static boolean servicing;
    private static String url;
    private static String owner;
    private static String runtime;
    private static String database;
    private static int port;

    public static void main(String[] args) throws Exception {
        servicing = args.length > 0 && args[0].equals("--be07");
        if (servicing) args = java.util.Arrays.copyOfRange(args, 1, args.length);
        String version = servicing ? "07" : "06";
        database = "etf_be" + version;
        owner = "be" + version + "_owner";
        runtime = "be" + version + "_runtime";
        port = servicing ? 55438 : 55437;
        url = "jdbc:postgresql://127.0.0.1:" + port + "/" + database;
        var password = System.getenv("BE06_OWNER_PASSWORD");
        if (password == null || password.isBlank()) throw new IllegalStateException("Owner credential required.");
        if (args.length == 1 && args[0].equals("initialize")) {
            initialize(password);
            return;
        }
        if (args.length != 1 && !(args.length == 2 && args[0].equals("expire-fixture"))) {
            throw new IllegalArgumentException("Choose initialize, baseline, apply-reviewed-v7 or expire-fixture <id>.");
        }
        try (var connection = DriverManager.getConnection(url, owner, password); var sql = connection.createStatement()) {
            try (var scope = sql.executeQuery("""
                    select current_database() = '%s' and current_user = '%s'
                       and inet_server_addr() = '127.0.0.1'::inet and inet_server_port() = %d
                       and exists (select from pg_roles where rolname = '%s'
                                   and rolcanlogin and not (rolsuper or rolcreatedb or rolcreaterole))
                    """.formatted(database, owner, port, runtime))) {
                if (!scope.next() || !scope.getBoolean(1)) throw new IllegalStateException("Unexpected database scope.");
            }

            if (servicing && args[0].equals("apply-reviewed-v8")) {
                applyV8(connection, password);
                return;
            }
            if (servicing && args[0].equals("verify-v8-rollback")) {
                verifyDuplicateRollback(connection);
                return;
            }

            if (args[0].equals("expire-fixture")) {
                try (var expire = connection.prepareStatement("""
                        update loan_quotations set expires_at = created_at + interval '1 microsecond'
                        where id = ? and left(idempotency_key, 12) = 'qa06-expiry-'
                          and not exists (select from loan_applications where quote_id = loan_quotations.id)
                        """)) {
                    expire.setObject(1, java.util.UUID.fromString(args[1]));
                    if (expire.executeUpdate() != 1) throw new IllegalStateException("Expected one disposable expiry fixture.");
                }
                return;
            }
            if (args[0].equals("baseline")) {
                var baseline = Flyway.configure().dataSource(url, owner, password)
                        .locations(ROOT, BASELINE).target("6").load();
                baseline.migrate();
                baseline.validate();
                seed(connection);
                execute(connection, "BE-06-V6-baseline-runtime-grants.sql");
                System.out.println("Disposable BE-06 V6 baseline ready.");
                return;
            }
            if (!args[0].equals("apply-reviewed-v7")) throw new IllegalArgumentException("Unknown action.");

            var flyway = Flyway.configure().dataSource(url, owner, password).locations(ROOT, BASELINE, ACCEPTANCE).load();
            var current = flyway.info().current();
            if (current == null || !java.util.Set.of("6", "7").contains(current.getVersion().getVersion())) {
                throw new IllegalStateException("Create the isolated V6 baseline first.");
            }
            var before = snapshot(connection);
            try (var fixture = sql.executeQuery("""
                    select exists (select from users where id = '00000000-0000-0000-0000-000000060001')
                       and exists (select from loan_quotations where profile_id = '00000000-0000-0000-0000-000000060001')
                       and exists (select from verification_attempts where profile_id = '00000000-0000-0000-0000-000000060001')
                    """)) {
                if (!fixture.next() || !fixture.getBoolean(1)) throw new IllegalStateException("Missing seeded V6 baseline.");
            }
            flyway.migrate();
            flyway.validate();
            if (!before.equals(snapshot(connection))) throw new IllegalStateException("V7 changed V1–V6 rows.");
            execute(connection, "BE-06-V7-runtime-grants.sql");
            try (var grants = sql.executeQuery("""
                    select bool_and(has_table_privilege('%1$s', name, 'SELECT')
                                    and has_table_privilege('%1$s', name, 'INSERT')
                                    and not has_table_privilege('%1$s', name, 'UPDATE,DELETE,TRUNCATE'))
                    from unnest(array['public.loan_quote_documents', 'public.loan_applications']) names(name)
                    """.formatted(runtime))) {
                if (!grants.next() || !grants.getBoolean(1)) throw new IllegalStateException("Unexpected acceptance grants.");
            }
            try (var history = sql.executeQuery("select string_agg(version, ',' order by installed_rank) from flyway_schema_history where success")) {
                if (!history.next() || !"1,2,3,4,5,6,7".equals(history.getString(1))) {
                    throw new IllegalStateException("Unexpected migration history.");
                }
                System.out.println("Flyway history: " + history.getString(1));
            }
            System.out.println("Isolated V7 validated with seeded V1–V6 rows preserved and insert-only writes.");
        }
    }

    private static void initialize(String password) throws Exception {
        var runtimePassword = System.getenv("BE06_RUNTIME_PASSWORD");
        if (runtimePassword == null || !runtimePassword.matches("[0-9a-f]{32}")) {
            throw new IllegalStateException("A generated runtime credential is required.");
        }
        try (var connection = DriverManager.getConnection(url.replace("/" + database, "/postgres"), owner, password);
             var sql = connection.createStatement()) {
            try (var scope = sql.executeQuery("""
                    select current_user = '%s' and inet_server_addr() = '127.0.0.1'::inet
                       and inet_server_port() = %d
                    """.formatted(owner, port))) {
                if (!scope.next() || !scope.getBoolean(1)) throw new IllegalStateException("Unexpected cluster scope.");
            }
            ensureLogin(connection, runtime, runtimePassword);
            if (servicing) {
                ensureLogin(connection, "be07_operator", System.getenv("BE07_OPERATOR_PASSWORD"));
            }
            try (var present = sql.executeQuery("select from pg_database where datname = '" + database + "'")) {
                if (!present.next()) sql.execute("create database " + database + " owner " + owner);
            }
        }
    }

    private static void ensureLogin(java.sql.Connection connection, String role, String credential) throws Exception {
        if (credential == null || !credential.matches("[0-9a-f]{32}")) throw new IllegalStateException("A generated QA credential is required.");
        try (var sql = connection.createStatement(); var existing = sql.executeQuery("select from pg_roles where rolname = '" + role + "'")) {
            if (!existing.next()) sql.execute("create role " + role + " login password '" + credential + "'");
        }
    }

    private static void applyV8(java.sql.Connection connection, String password) throws Exception {
        var flyway = Flyway.configure().dataSource(url, owner, password).locations(ROOT, BASELINE, ACCEPTANCE, SERVICING).load();
        var current = flyway.info().current();
        if (current == null || !java.util.Set.of("7", "8").contains(current.getVersion().getVersion())) {
            throw new IllegalStateException("Create the isolated V7 baseline first.");
        }
        boolean upgrade = current.getVersion().getVersion().equals("7");
        if (upgrade) execute(connection, "BE-07-V7-upgrade-fixture.sql");
        var baseline = snapshot(connection);
        var accepted = acceptanceSnapshot(connection);
        flyway.migrate();
        flyway.validate();
        if (!baseline.equals(snapshot(connection)) || !accepted.equals(acceptanceSnapshot(connection))) {
            throw new IllegalStateException("V8 changed accepted history.");
        }
        execute(connection, "BE-07-V8-runtime-grants.sql");
        try (var sql = connection.createStatement(); var check = sql.executeQuery("""
                select (select string_agg(version, ',' order by installed_rank) from flyway_schema_history where success) = '1,2,3,4,5,6,7,8'
                    and has_table_privilege('be07_runtime', 'synthetic_loans', 'SELECT')
                    and not has_table_privilege('be07_runtime', 'synthetic_loans', 'INSERT,UPDATE,DELETE,TRUNCATE')
                    and not has_table_privilege('be07_operator', 'loan_reservations', 'DELETE')
                    and not has_function_privilege('be07_runtime', 'cancel_synthetic_application(uuid,uuid,text)', 'EXECUTE')
                    and has_function_privilege('be07_operator', 'cancel_synthetic_application(uuid,uuid,text)', 'EXECUTE')
                    and (not %s or exists (select 1 from loan_reservations
                        where application_id = '00000000-0000-0000-0000-000000070002'))
                """.formatted(upgrade))) {
            if (!check.next() || !check.getBoolean(1)) throw new IllegalStateException("V8 history, grant or backfill check failed.");
        }
        System.out.println("Flyway history V1-V8, accepted rows, reservation backfill and scoped grants validated.");
    }

    private static void verifyDuplicateRollback(java.sql.Connection connection) throws Exception {
        var path = "/db/loan-servicing-local/V8__Create_synthetic_loan_servicing.sql";
        String migration;
        try (var source = ProvisionBe06.class.getResourceAsStream(path)) {
            if (source == null) throw new IllegalStateException("Missing packaged V8 SQL.");
            migration = new String(source.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
        }
        connection.setAutoCommit(false);
        try (var sql = connection.createStatement()) {
            sql.execute("""
                    create schema qa07_duplicate_rollback;
                    set local search_path = qa07_duplicate_rollback, pg_catalog;
                    create table loan_applications (profile_id uuid not null, id uuid primary key);
                    insert into loan_applications values
                        ('00000000-0000-0000-0000-000000070000','00000000-0000-0000-0000-000000070001'),
                        ('00000000-0000-0000-0000-000000070000','00000000-0000-0000-0000-000000070002');
                    """);
            var before = connection.setSavepoint();
            try {
                sql.execute(migration);
                throw new IllegalStateException("V8 accepted duplicate legacy owners.");
            } catch (java.sql.SQLException expected) {
                if (!"23505".equals(expected.getSQLState())) throw expected;
                connection.rollback(before);
            }
            try (var result = sql.executeQuery("""
                    select to_regclass('qa07_duplicate_rollback.loan_reservations') is null
                       and not exists(select from pg_constraint where conrelid = 'loan_applications'::regclass
                           and conname = 'loan_applications_owner_id_unique')
                       and (select count(*) from loan_applications) = 2
                    """)) {
                if (!result.next() || !result.getBoolean(1)) throw new IllegalStateException("V8 duplicate rollback changed legacy rows or schema.");
            }
        } finally {
            connection.rollback();
            connection.setAutoCommit(true);
        }
        System.out.println("V8 duplicate-owner rollback validated on isolated PostgreSQL.");
    }

    private static void seed(java.sql.Connection connection) throws Exception {
        connection.setAutoCommit(false);
        try (var sql = connection.createStatement()) {
            if (sql.executeUpdate("""
                    insert into users (id,mobile_number,full_name,is_active,created_at,updated_at)
                    values ('%s','9000060000','QA V6 Preservation',true,now(),now()) on conflict (id) do nothing
                    """.formatted(SEED)) == 1) {
                sql.execute("""
                        insert into borrower_profiles (user_id,date_of_birth,employment,monthly_income,external_emi,
                             masked_pan,pan_provider_reference,pan_verified_at,pan_consent_version,pan_consented_at,
                             created_at,updated_at,financial_revision)
                        values ('%s','1990-02-13','SALARIED',42000,1000,'******000Z','qa06-v6-pan',now(),1,now(),now(),now(),0)
                        """.formatted(SEED));
                sql.execute("""
                        insert into eligibility_assessments (id,profile_id,financial_revision,idempotency_key,kind,state,
                             consent_version,consented_at,created_at,updated_at,processing_deadline,result_expires_at,
                             decision,approved_limit_paise,affordable_monthly_emi_paise,offer_reference,synthetic)
                        values ('00000000-0000-0000-0000-000000060002','%s',0,'qa06-v6','INITIAL','COMPLETED',
                             1,now(),now(),now(),now()+interval '20 seconds',now()+interval '1 day',
                             'ELIGIBLE',1000000,900000,'00000000-0000-0000-0000-000000060003',true)
                        """.formatted(SEED));
                sql.execute("""
                        insert into loan_quotations values ('00000000-0000-0000-0000-000000060004','%s',0,
                             '00000000-0000-0000-0000-000000060002','qa06-v6',1000000,6,'fixture',now(),now()+interval '1 hour','{}')
                        """.formatted(SEED));
                sql.execute("""
                        insert into verification_attempts values ('00000000-0000-0000-0000-000000060005','%s',0,
                             '00000000-0000-0000-0000-000000060002','face','completed',
                             '00000000-0000-0000-0000-000000060006',1,now(),now(),now()+interval '5 minutes',now(),true)
                        """.formatted(SEED));
            }
            connection.commit();
        } finally {
            connection.rollback();
            connection.setAutoCommit(true);
        }
    }

    private static void execute(java.sql.Connection connection, String name) throws Exception {
        var text = Files.readString(Path.of("docs", name));
        if (servicing && name.startsWith("BE-06-")) text = text.replace("etf_be06", database).replace("be06_runtime", runtime);
        try (var statement = connection.createStatement()) {
            statement.execute(text);
        }
    }

    private static Map<String, String> snapshot(java.sql.Connection connection) throws Exception {
        var result = new LinkedHashMap<String, String>();
        for (String table : new String[]{"users", "user_sessions", "otp_challenges", "password_grants",
                "borrower_profiles", "eligibility_assessments", "loan_quotations", "verification_attempts",
                "flyway_schema_history"}) {
            String filter = table.equals("flyway_schema_history") ? " where version::int <= 6" : "";
            try (var sql = connection.createStatement(); var rows = sql.executeQuery(
                    "select md5(coalesce(string_agg(j, '' order by j), '')) from " +
                    "(select to_jsonb(t)::text j from " + table + " t" + filter + ") rows")) {
                rows.next();
                result.put(table, rows.getString(1));
            }
        }
        return result;
    }

    private static String acceptanceSnapshot(java.sql.Connection connection) throws Exception {
        try (var sql = connection.createStatement(); var row = sql.executeQuery("""
                select md5(coalesce(string_agg(j, '' order by j), '')) from (
                    select to_jsonb(d)::text j from loan_quote_documents d
                    union all select to_jsonb(a)::text from loan_applications a) accepted
                """)) {
            row.next();
            return row.getString(1);
        }
    }
}
