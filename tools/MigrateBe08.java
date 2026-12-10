import org.flywaydb.core.Flyway;
import java.sql.DriverManager;
import java.nio.file.Files;
import java.nio.file.Path;

class MigrateBe08 {
    public static void main(String[] args) throws Exception {
        boolean handover = args[0].equals("--handover");
        String database = handover ? "etf_qa_handover" : args[0];
        if (!handover && !database.equals("etf_be08_rehearsal") && !database.equals("etf_borrower_dev")) {
            throw new IllegalArgumentException("Unexpected BE-08 target.");
        }
        String url = "jdbc:postgresql://127.0.0.1:" + (handover ? 5432 : 55439) + "/" + database
                + "?sslmode=disable&connectTimeout=4";
        String login = handover ? "etf_qa_handover_admin" : "borrower_dev_admin";
        String owner = handover ? "etf_qa_handover_owner" : "borrower_dev_owner";
        String password = System.getenv("PGPASSWORD");
        if (password == null || password.isBlank()) throw new IllegalStateException("Owner launcher credential required.");
        if (handover) {
            try (var db = DriverManager.getConnection(url, login, password);
                 var sql = db.createStatement();
                 var scope = sql.executeQuery("""
                         select pg_get_userbyid(datdba) = 'etf_qa_handover_owner'
                         from pg_database where datname = current_database()
                         """)) {
                if (!scope.next() || !scope.getBoolean(1)) throw new IllegalStateException("Unexpected handover database owner.");
            }
        }
        var flyway = Flyway.configure().dataSource(url, login, password).initSql("set role " + owner)
                .connectRetries(1)
                .locations("classpath:db/migration", "classpath:db/borrower-local", "classpath:db/loan-acceptance-local",
                        "classpath:db/loan-servicing-local",
                        handover ? "classpath:db/loan-payments-local" : "filesystem:" + args[1])
                .target("9").load();
        flyway.migrate();
        flyway.validate();
        try (var db = DriverManager.getConnection(url, login, password); var sql = db.createStatement()) {
            db.setAutoCommit(false);
            sql.execute("set local role " + owner);
            if (handover) {
                var docs = Path.of(args[1], "docs");
                // Apply the reviewed grants in one transaction. The baseline script has its own transaction markers.
                for (String name : new String[]{"BE-06-V6-baseline-runtime-grants.sql", "BE-06-V7-runtime-grants.sql",
                        "BE-07-V8-runtime-grants.sql", "BE-08-V9-runtime-grants-proposed.sql"}) {
                    sql.execute(Files.readString(docs.resolve(name)).replace("BEGIN;", "").replace("COMMIT;", "")
                            .replace("etf_be06", database).replace("etf_be07", database)
                            .replace("be06_runtime", "etf_qa_handover_runtime")
                            .replace("be07_runtime", "etf_qa_handover_runtime")
                            .replace("be07_operator", "etf_qa_handover_operator")
                            .replace("borrower_dev_", "etf_qa_handover_"));
                }
                var privileges = Files.readString(Path.of(args[1], "tools", "be08-privileges.sql"))
                        .replace("borrower_dev_", "etf_qa_handover_");
                try (var check = sql.executeQuery(privileges)) {
                    if (!check.next() || !check.getBoolean(1)) throw new IllegalStateException("Handover V9 privilege check failed.");
                }
            } else {
                sql.execute(Files.readString(Path.of(args[2])));
            }
            db.commit();
        }
    }
}
