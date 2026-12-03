import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.DriverManager;
import java.util.LinkedHashMap;
import java.util.Map;
import org.flywaydb.core.Flyway;

class ProvisionBe06 {
    private static final String URL = "jdbc:postgresql://127.0.0.1:55437/etf_be06";
    private static final String OWNER = "be06_owner";
    private static final String BASELINE = "classpath:db/borrower-local";
    private static final String ROOT = "classpath:db/migration";
    private static final String ACCEPTANCE = "classpath:db/loan-acceptance-local";
    private static final String SEED = "00000000-0000-0000-0000-000000060001";

    public static void main(String[] args) throws Exception {
        var password = System.getenv("BE06_OWNER_PASSWORD");
        if (password == null || password.isBlank()) throw new IllegalStateException("Owner credential required.");
        if (args.length == 1 && args[0].equals("initialize")) {
            initialize(password);
            return;
        }
        if (args.length != 1 && !(args.length == 2 && args[0].equals("expire-fixture"))) {
            throw new IllegalArgumentException("Choose initialize, baseline, apply-reviewed-v7 or expire-fixture <id>.");
        }
        try (var connection = DriverManager.getConnection(URL, OWNER, password); var sql = connection.createStatement()) {
            try (var scope = sql.executeQuery("""
                    select current_database() = 'etf_be06' and current_user = 'be06_owner'
                       and inet_server_addr() = '127.0.0.1'::inet and inet_server_port() = 55437
                       and exists (select from pg_roles where rolname = 'be06_runtime'
                                   and rolcanlogin and not (rolsuper or rolcreatedb or rolcreaterole))
                    """)) {
                if (!scope.next() || !scope.getBoolean(1)) throw new IllegalStateException("Unexpected database scope.");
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
                var baseline = Flyway.configure().dataSource(URL, OWNER, password)
                        .locations(ROOT, BASELINE).target("6").load();
                baseline.migrate();
                baseline.validate();
                seed(connection);
                execute(connection, "BE-06-V6-baseline-runtime-grants.sql");
                System.out.println("Disposable BE-06 V6 baseline ready.");
                return;
            }
            if (!args[0].equals("apply-reviewed-v7")) throw new IllegalArgumentException("Unknown action.");

            var flyway = Flyway.configure().dataSource(URL, OWNER, password).locations(ROOT, BASELINE, ACCEPTANCE).load();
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
                    select bool_and(has_table_privilege('be06_runtime', name, 'SELECT')
                                    and has_table_privilege('be06_runtime', name, 'INSERT')
                                    and not has_table_privilege('be06_runtime', name, 'UPDATE,DELETE,TRUNCATE'))
                    from unnest(array['public.loan_quote_documents', 'public.loan_applications']) names(name)
                    """)) {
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
        try (var connection = DriverManager.getConnection(URL.replace("/etf_be06", "/postgres"), OWNER, password);
             var sql = connection.createStatement()) {
            try (var scope = sql.executeQuery("""
                    select current_user = 'be06_owner' and inet_server_addr() = '127.0.0.1'::inet
                       and inet_server_port() = 55437
                    """)) {
                if (!scope.next() || !scope.getBoolean(1)) throw new IllegalStateException("Unexpected cluster scope.");
            }
            try (var role = sql.executeQuery("select from pg_roles where rolname = 'be06_runtime'")) {
                if (!role.next()) sql.execute("create role be06_runtime login password '" + runtimePassword + "'");
            }
            try (var database = sql.executeQuery("select from pg_database where datname = 'etf_be06'")) {
                if (!database.next()) sql.execute("create database etf_be06 owner be06_owner");
            }
        }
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
}
