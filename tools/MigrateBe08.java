import org.flywaydb.core.Flyway;
import java.sql.DriverManager;
import java.nio.file.Files;
import java.nio.file.Path;

class MigrateBe08 {
    public static void main(String[] args) throws Exception {
        String database = args[0];
        if (!database.equals("etf_be08_rehearsal") && !database.equals("etf_borrower_dev")) {
            throw new IllegalArgumentException("Unexpected BE-08 target.");
        }
        String url = "jdbc:postgresql://127.0.0.1:55439/" + database + "?sslmode=disable";
        String login = "borrower_dev_admin";
        String password = System.getenv("PGPASSWORD");
        if (password == null || password.isBlank()) throw new IllegalStateException("Owner launcher credential required.");
        var flyway = Flyway.configure().dataSource(url, login, password).initSql("set role borrower_dev_owner")
                .connectRetries(1)
                .locations("classpath:db/migration", "classpath:db/borrower-local", "classpath:db/loan-acceptance-local",
                        "classpath:db/loan-servicing-local", "filesystem:" + args[1]).load();
        flyway.migrate();
        flyway.validate();
        try (var db = DriverManager.getConnection(url, login, password); var sql = db.createStatement()) {
            db.setAutoCommit(false);
            sql.execute("set local role borrower_dev_owner");
            sql.execute(Files.readString(Path.of(args[2])));
            db.commit();
        }
    }
}
