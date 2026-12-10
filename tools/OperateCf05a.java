import com.etfloans.backend.service.CashfreeSandboxPayouts;
import java.io.IOException;
import java.time.ZoneOffset;
import java.sql.Connection;
import java.sql.DriverManager;
import java.util.ArrayList;
import java.util.UUID;

class OperateCf05a {
    public static void main(String[] args) throws Exception {
        try {
            if (args.length == 2 && args[0].equals("--cf05a") && args[1].equals("reconcile-all")) {
                reconcileAll();
            } else {
                System.out.println(payout(args));
            }
        } catch (java.sql.SQLException failure) {
            throw new IllegalStateException("Sandbox payout database operation failed (SQLSTATE " + failure.getSQLState() + ")");
        }
    }

    private record Application(UUID owner, UUID id) {}

    private static void reconcileAll() throws Exception {
        var applications = new ArrayList<Application>();
        try (var db = connect(false); var query = db.prepareStatement("""
                select profile_id, application_id from public.cashfree_sandbox_disbursements
                where state in ('submitting', 'uncertain', 'pending', 'confirmed')
                order by last_checked_at nulls first, application_id
                """); var rows = query.executeQuery()) {
            while (rows.next()) applications.add(new Application(rows.getObject(1, UUID.class), rows.getObject(2, UUID.class)));
        }
        int errors = 0;
        for (var application : applications) {
            try {
                System.out.println(payout(new String[]{"--cf05a", "reconcile", application.owner.toString(), application.id.toString()}));
            } catch (IOException failure) {
                System.out.println(failure.getMessage());
                errors++;
            } catch (java.sql.SQLException failure) {
                errors++;
            }
        }
        if (errors > 0) throw new IllegalStateException(errors + " sandbox reconciliation operations require review");
        System.out.println("Checked " + applications.size() + " sandbox payout records");
    }

    private static Connection connect(boolean approval) throws java.sql.SQLException {
        int port = switch (System.getenv().getOrDefault("CF05A_FIXTURE_PORT", "55450")) {
            case "5432" -> 5432;
            case "55450" -> 55450;
            default -> throw new IllegalArgumentException("Unexpected CF-05A fixture port");
        };
        String role = approval ? "borrower_dev_operator" : "cf05a_payout_worker";
        String password = System.getenv(approval ? "BE07_OPERATOR_PASSWORD" : "CF05A_WORKER_PASSWORD");
        if (password == null || password.isBlank()) throw new IllegalStateException("Fixture payout credential is required");
        Connection db = DriverManager.getConnection("jdbc:postgresql://127.0.0.1:" + port + "/etf_cf05a_fixture?connectTimeout=4",
                role, password);
        try (var scope = db.prepareStatement("""
                select current_database() = 'etf_cf05a_fixture' and session_user = ?
                    and inet_server_addr() = '127.0.0.1'::inet and inet_server_port() in (5432, 55450)
                    and to_regclass('public.cashfree_sandbox_disbursements') is not null
                """)) {
            scope.setString(1, role);
            try (var check = scope.executeQuery()) {
                if (!check.next() || !check.getBoolean(1)) throw new IllegalStateException("Unexpected CF-05A database scope");
            }
            return db;
        } catch (java.sql.SQLException | RuntimeException error) {
            db.close();
            throw error;
        }
    }

    private static String payout(String[] args) throws Exception {
        if (args.length != 4 || !args[0].equals("--cf05a") || !java.util.Set.of("approve", "submit", "reconcile").contains(args[1])) {
            throw new IllegalArgumentException("Use --cf05a approve|submit|reconcile <borrower> <application>");
        }
        UUID owner = UUID.fromString(args[2]);
        UUID application = UUID.fromString(args[3]);
        boolean approval = args[1].equals("approve");
        try (var db = connect(approval)) {
            // Hold the session lock across the durable claim and provider calls. Closing the connection releases it.
            try (var lock = db.prepareStatement("select pg_advisory_lock(hashtextextended('etf-servicing:' || ?::text, 0))")) {
                lock.setObject(1, application);
                lock.execute();
            }
            db.setAutoCommit(false);
            if (approval) return approvePayout(db, owner, application);

            var payout = readPayout(db, owner, application);
            var provider = new CashfreeSandboxPayouts();
            String submission = "";
            if (args[1].equals("submit") && payout.state.equals("authorized")) {
                validatePayoutQuote(db, owner, application, payout.amountPaise, true);
                db.commit();
                provider.ensureBeneficiary(payout.beneficiaryId);
                validatePayoutQuote(db, owner, application, payout.amountPaise, true);
                try (var claim = db.prepareStatement("""
                        update public.cashfree_sandbox_disbursements set state = 'submitting', updated_at = clock_timestamp()
                        where application_id = ? and profile_id = ? and state = 'authorized'
                        """)) {
                    claim.setObject(1, application);
                    claim.setObject(2, owner);
                    if (claim.executeUpdate() != 1) throw new IllegalStateException("Payout was already claimed");
                }
                db.commit();
                try { submission = "Submission HTTP " + provider.submit(payout.transferId, payout.beneficiaryId, payout.amountPaise) + ". "; }
                catch (IOException uncertain) { submission = "Submission outcome uncertain. "; }
                payout = readPayout(db, owner, application);
            }
            if (payout.state.equals("authorized")) return "Payout authorized and awaiting submission";
            try {
                return submission + reconcilePayout(db, owner, application, payout, provider);
            } catch (IOException unavailable) {
                throw new IOException(submission + unavailable.getMessage());
            }
        }
    }

    private static OperateBe07.Accepted validatePayoutQuote(Connection db, UUID owner, UUID application,
                                                            Long expectedAmount, boolean checkDueDate) throws Exception {
        var accepted = OperateBe07.acceptedQuote(db, owner, application, true);
        OperateBe07.validate(accepted);
        long proceeds = accepted.quote().netProceedsPaise();
        if ((checkDueDate && !accepted.today().isBefore(accepted.quote().firstDueDate())) || proceeds < 100
                || proceeds > accepted.principalPaise() || (expectedAmount != null && proceeds != expectedAmount)) {
            throw new IllegalStateException("Accepted quotation is ineligible for sandbox payout");
        }
        return accepted;
    }

    private static String approvePayout(Connection db, UUID owner, UUID application) throws Exception {
        var accepted = validatePayoutQuote(db, owner, application, null, true);
        try (var active = db.prepareStatement("select 1 from public.synthetic_loans where application_id = ?")) {
            active.setObject(1, application);
            try (var row = active.executeQuery()) {
                if (row.next()) throw new IllegalStateException("Application already has an active loan");
            }
        }
        try (var beneficiary = db.prepareStatement("""
                insert into public.cashfree_sandbox_beneficiaries(profile_id, beneficiary_id, fixture_key)
                values (?, ?, 'bank_success') on conflict (profile_id) do nothing
                """)) {
            beneficiary.setObject(1, owner);
            beneficiary.setString(2, "ETF" + UUID.randomUUID().toString().replace("-", ""));
            beneficiary.executeUpdate();
        }
        try (var insert = db.prepareStatement("""
                insert into public.cashfree_sandbox_disbursements
                    (application_id, profile_id, beneficiary_id, transfer_id, amount_paise, state)
                select ?, profile_id, beneficiary_id, ?, ?, 'authorized'
                from public.cashfree_sandbox_beneficiaries where profile_id = ?
                on conflict (application_id) do nothing
                """)) {
            insert.setObject(1, application);
            insert.setString(2, "ETF" + UUID.randomUUID().toString().replace("-", ""));
            insert.setLong(3, accepted.quote().netProceedsPaise());
            insert.setObject(4, owner);
            insert.executeUpdate();
        }
        var payout = readPayout(db, owner, application);
        db.commit();
        return "Payout state " + payout.state;
    }

    private record Payout(String state, String transferId, String beneficiaryId, long amountPaise,
                          String providerId, java.time.OffsetDateTime observed, boolean activated) {}

    private static Payout readPayout(Connection db, UUID owner, UUID application) throws Exception {
        try (var query = db.prepareStatement("""
                select state, transfer_id, beneficiary_id, amount_paise, cf_transfer_id, provider_updated_at, activated_at
                from public.cashfree_sandbox_disbursements where application_id = ? and profile_id = ?
                """)) {
            query.setObject(1, application);
            query.setObject(2, owner);
            try (var row = query.executeQuery()) {
                if (row.next()) return new Payout(row.getString(1), row.getString(2), row.getString(3), row.getLong(4),
                        row.getString(5), row.getObject(6, java.time.OffsetDateTime.class), row.getObject(7) != null);
            }
        }
        throw new IllegalStateException("No authorized sandbox payout for this borrower and application");
    }

    private static String reconcilePayout(Connection db, UUID owner, UUID application, Payout payout,
                                          CashfreeSandboxPayouts provider) throws Exception {
        CashfreeSandboxPayouts.Status status;
        try {
            status = provider.lookup(payout.transferId, payout.beneficiaryId, payout.amountPaise);
        } catch (IOException unavailable) {
            try (var update = db.prepareStatement("""
                    update public.cashfree_sandbox_disbursements
                    set state = case when state = 'submitting' then 'uncertain' else state end,
                        updated_at = clock_timestamp(), last_checked_at = clock_timestamp()
                    where application_id = ?
                    """)) {
                update.setObject(1, application);
                update.executeUpdate();
            }
            db.commit();
            throw new IOException(unavailable.getMessage() + ". Reconcile the same reference.");
        }
        if ((payout.providerId != null && !payout.providerId.equals(status.providerId()))
                || (!status.state().equals("reversed") && payout.observed != null && status.updatedAt().isBefore(payout.observed.toInstant()))
                || (payout.state.equals("reversed") && !status.state().equals("reversed"))
                || (payout.state.equals("confirmed") && !java.util.Set.of("confirmed", "reversed").contains(status.state()))) {
            throw new IOException("Transfer status did not match the recorded history. Operator review required.");
        }
        if (status.state().equals("confirmed") && !payout.activated) {
            try {
                validatePayoutQuote(db, owner, application, payout.amountPaise, false);
            } catch (IllegalStateException mismatch) {
                throw new IOException("Confirmed transfer could not be matched to the accepted quotation. Operator review required.");
            }
        }
        try (var update = db.prepareStatement("""
                update public.cashfree_sandbox_disbursements set state = ?, cf_transfer_id = ?, provider_status = ?,
                    provider_status_code = ?, provider_updated_at = ?, last_checked_at = clock_timestamp(),
                    updated_at = clock_timestamp() where application_id = ?
                """)) {
            update.setString(1, status.state());
            update.setString(2, status.providerId());
            update.setString(3, status.status());
            update.setString(4, status.code());
            update.setObject(5, status.updatedAt().atOffset(ZoneOffset.UTC));
            update.setObject(6, application);
            update.executeUpdate();
        }
        if (status.state().equals("confirmed") && !payout.activated) {
            var recorded = db.setSavepoint();
            try {
                OperateBe07.activate(db, owner, application);
                try (var mark = db.prepareStatement("""
                        update public.cashfree_sandbox_disbursements set activated_at = clock_timestamp()
                        where application_id = ?
                        """)) {
                    mark.setObject(1, application);
                    mark.executeUpdate();
                }
            } catch (Exception activationFailure) {
                db.rollback(recorded);
                db.commit();
                return "Credit confirmed. Activation requires operator review.";
            }
        }
        db.commit();
        return "Verified transfer " + status.status() + "/" + status.code() + " (" + status.state() + ")";
    }

}
