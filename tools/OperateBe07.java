import com.etfloans.backend.dto.LoanQuotationDtos.Quote;
import com.fasterxml.jackson.databind.json.JsonMapper;
import com.fasterxml.jackson.datatype.jsr310.JavaTimeModule;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.sql.Connection;
import java.sql.DriverManager;
import java.time.LocalDate;
import java.util.UUID;

class OperateBe07 {
    private static final JsonMapper JSON = JsonMapper.builder().addModule(new JavaTimeModule()).build();

    public static void main(String[] args) throws Exception {
        if (args.length == 1 && (args[0].equals("--be08-rehearsal-batch") || args[0].equals("--be08-handover-batch"))) {
            String target = args[0].replace("-batch", "");
            var input = new BufferedReader(new InputStreamReader(System.in));
            for (String line; (line = input.readLine()) != null; ) {
                try {
                    System.out.println("OK " + operate((target + " " + line).split(" ")));
                } catch (Exception error) {
                    System.out.println("ERROR " + error.getMessage().replaceAll("[\\r\\n]+", " "));
                }
            }
            return;
        }
        System.out.println(operate(args));
    }

    private static String operate(String[] args) throws Exception {
        boolean rehearsal = args.length > 0 && args[0].equals("--be08-rehearsal");
        boolean handover = args.length > 0 && args[0].equals("--be08-handover");
        boolean persistent = args.length > 0 && args[0].equals("--be08");
        boolean be08 = handover || rehearsal || persistent;
        if (be08) args = java.util.Arrays.copyOfRange(args, 1, args.length);
        String database = handover ? "etf_qa_handover" : rehearsal ? "etf_be08_rehearsal" : persistent ? "etf_borrower_dev" : "etf_be07";
        String role = handover ? "etf_qa_handover_operator" : be08 ? "borrower_dev_operator" : "be07_operator";
        int port = handover ? 5432 : be08 ? be08Port() : 55438;
        boolean activate = args.length == 3 && args[0].equals("activate");
        boolean cancel = args.length == 4 && args[0].equals("cancel")
                && (args[3].equals("operator_cancelled") || args[3].equals("missed_first_due_date"));
        boolean resolve = be08 && args.length == 4 && args[0].equals("resolve")
                && (args[3].equals("succeeded") || args[3].equals("failed"));
        if (!activate && !cancel && !resolve) {
            throw new IllegalArgumentException("Use activate <borrower> <application>, cancel <borrower> <application> <reason>, or BE-08 resolve <borrower> <payment> <outcome>.");
        }
        UUID owner = UUID.fromString(args[1]);
        UUID application = UUID.fromString(args[2]);
        String password = System.getenv("BE07_OPERATOR_PASSWORD");
        if (password == null || password.isBlank()) throw new IllegalStateException("QA operator credential is required.");
        String url = "jdbc:postgresql://127.0.0.1:" + port + "/" + database
                + (be08 ? "?sslmode=disable&connectTimeout=4" : "");
        try (var db = DriverManager.getConnection(url, role, password)) {
            db.setAutoCommit(false);
            try (var scope = db.prepareStatement("""
                    select current_database() = ? and session_user = ?
                       and inet_server_addr() = '127.0.0.1'::inet and inet_server_port() = ?
                    """)) {
                scope.setString(1, database);
                scope.setString(2, role);
                scope.setInt(3, port);
                try (var check = scope.executeQuery()) {
                    if (!check.next() || !check.getBoolean(1)) throw new IllegalStateException("Unexpected operator database scope.");
                }
            }
            if (resolve) {
                try (var query = db.prepareStatement("select public.be08_resolve_payment(?, ?, ?)")) {
                    query.setObject(1, owner);
                    query.setObject(2, application);
                    query.setString(3, args[3]);
                    try (var result = query.executeQuery()) {
                        if (!result.next()) throw new IllegalStateException("Payment was not resolved.");
                        db.commit();
                    }
                }
                return "Synthetic payment resolved: " + application;
            }
            try (var lock = db.prepareStatement("select pg_advisory_xact_lock(hashtextextended('etf-servicing:' || ?::text, 0))")) {
                lock.setObject(1, application);
                lock.execute();
            }
            try {
                String result = activate ? "Active synthetic loan " + activate(db, owner, application)
                        : "Synthetic cancellation recorded at " + cancel(db, owner, application, args[3]);
                db.commit();
                return result;
            } catch (Exception failure) {
                db.rollback();
                throw failure;
            }
        }
    }

    private static int be08Port() {
        String configured = System.getenv("BE08_OPERATOR_PORT");
        if (configured == null || configured.equals("5432")) return 5432;
        if (configured.equals("55439")) return 55439;
        throw new IllegalArgumentException("Unexpected BE-08 operator port.");
    }

    static UUID activate(Connection db, UUID owner, UUID application) throws Exception {
        try (var existing = db.prepareStatement("select id from synthetic_loans where profile_id = ? and application_id = ?")) {
            existing.setObject(1, owner);
            existing.setObject(2, application);
            try (var record = existing.executeQuery()) {
                if (record.next()) return record.getObject(1, UUID.class);
            }
        }
        var accepted = acceptedQuote(db, owner, application, true);
        if (!accepted.today.isBefore(accepted.quote.firstDueDate())) {
            throw new IllegalStateException("First accepted due date reached. An operator may cancel the submission.");
        }
        validate(accepted);
        UUID loan = UUID.randomUUID();
        try (var insert = db.prepareStatement("""
                insert into synthetic_loans (id, profile_id, application_id, activated_at)
                select ?, ?, ?, clock_timestamp()
                where (clock_timestamp() at time zone 'Asia/Kolkata')::date < ?
                """)) {
            insert.setObject(1, loan);
            insert.setObject(2, owner);
            insert.setObject(3, application);
            insert.setObject(4, accepted.quote.firstDueDate());
            if (insert.executeUpdate() != 1) throw new IllegalStateException("First accepted due date reached.");
        }
        try (var insert = db.prepareStatement("""
                insert into loan_installments (loan_id, number, due_date, principal_paise, interest_paise, total_paise)
                values (?, ?, ?, ?, ?, ?)
                """)) {
            for (var emi : accepted.quote.schedule()) {
                insert.setObject(1, loan);
                insert.setInt(2, emi.number());
                insert.setObject(3, emi.dueDate());
                insert.setLong(4, emi.principalPaise());
                insert.setLong(5, emi.interestPaise());
                insert.setLong(6, emi.amountPaise());
                insert.addBatch();
            }
            insert.executeBatch();
        }
        return loan;
    }

    private static Object cancel(Connection db, UUID owner, UUID application, String reason) throws Exception {
        if (reason.equals("missed_first_due_date")) {
            var accepted = acceptedQuote(db, owner, application, false);
            if (accepted.today.isBefore(accepted.quote.firstDueDate())) {
                throw new IllegalStateException("The first accepted due date has not been reached.");
            }
        }
        try (var call = db.prepareStatement("select cancel_synthetic_application(?, ?, ?)")) {
            call.setObject(1, owner);
            call.setObject(2, application);
            call.setString(3, reason);
            try (var result = call.executeQuery()) {
                if (result.next() && result.getObject(1) != null) return result.getObject(1);
            }
        }
        throw new IllegalStateException("No cancellable submission was found for this borrower.");
    }

    record Accepted(Quote quote, long principalPaise, int months, LocalDate today) {}

    static Accepted acceptedQuote(Connection db, UUID owner, UUID application, boolean requireReservation) throws Exception {
        try (var read = db.prepareStatement("""
                select q.quote_terms, q.principal_paise, q.tenure_months,
                       (clock_timestamp() at time zone 'Asia/Kolkata')::date as today
                from loan_applications a
                join loan_quotations q on (q.profile_id, q.id) = (a.profile_id, a.quote_id)
                where a.profile_id = ? and a.id = ? and (not ? or exists (
                    select 1 from loan_reservations r where (r.profile_id, r.application_id) = (a.profile_id, a.id)))
                """)) {
            read.setObject(1, owner);
            read.setObject(2, application);
            read.setBoolean(3, requireReservation);
            try (var row = read.executeQuery()) {
                if (row.next()) return new Accepted(JSON.readValue(row.getString(1), Quote.class),
                        row.getLong(2), row.getInt(3), row.getObject(4, LocalDate.class));
            }
        }
        throw new IllegalStateException("No matching submission was found for this borrower.");
    }

    static void validate(Accepted accepted) {
        var quote = accepted.quote;
        var schedule = quote.schedule();
        if (quote.principalPaise() != accepted.principalPaise || quote.months() != accepted.months
                || schedule.size() != accepted.months || schedule.isEmpty()
                || !quote.firstDueDate().equals(schedule.get(0).dueDate())) {
            throw new IllegalStateException("Accepted schedule does not match its quotation.");
        }
        long principal = 0, interest = 0, total = 0;
        LocalDate previous = null;
        for (int index = 0; index < schedule.size(); index++) {
            var emi = schedule.get(index);
            if (emi.number() != index + 1 || (previous != null && !emi.dueDate().isAfter(previous))
                    || emi.principalPaise() <= 0 || emi.interestPaise() < 0
                    || emi.amountPaise() != Math.addExact(emi.principalPaise(), emi.interestPaise())) {
                throw new IllegalStateException("Invalid accepted installment.");
            }
            principal = Math.addExact(principal, emi.principalPaise());
            interest = Math.addExact(interest, emi.interestPaise());
            total = Math.addExact(total, emi.amountPaise());
            previous = emi.dueDate();
        }
        if (principal != quote.principalPaise() || interest != quote.interestPaise() || total != quote.totalRepaymentPaise()) {
            throw new IllegalStateException("Accepted installment totals do not match the quotation.");
        }
    }
}
