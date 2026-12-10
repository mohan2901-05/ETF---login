package com.etfloans.backend.controller;

import com.etfloans.backend.service.EligibilityService;
import com.fasterxml.jackson.annotation.JsonInclude;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Profile;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.time.Instant;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.List;
import java.util.UUID;

@RestController
@RequestMapping("/api/borrower/loans/servicing")
@Profile("local & !test & !prod & !production")
@ConditionalOnProperty(name = "etf.loan-servicing.synthetic-enabled", havingValue = "true")
public class LoanServicingController {
    private static final ZoneId KOLKATA = ZoneId.of("Asia/Kolkata");
    private static final CacheControl PRIVATE = CacheControl.noStore().cachePrivate();
    private final JdbcClient jdbc;
    private final EligibilityService eligibility;
    private final boolean payments;
    private final boolean payoutFixture;
    private static final String SETTLED = """
            exists(select from synthetic_payment_attempts p where p.loan_id = i.loan_id
                   and p.installment_number = i.number and p.status = 'succeeded')
            """;

    public LoanServicingController(JdbcClient jdbc, EligibilityService eligibility,
                                  @Value("${etf.payments.synthetic-enabled:false}") boolean payments,
                                  @Value("${etf.payouts.sandbox-servicing-enabled:false}") boolean payoutFixture) {
        this.jdbc = jdbc;
        this.eligibility = eligibility;
        this.payments = payments;
        this.payoutFixture = payoutFixture;
    }

    public record Activity(UUID applicationId, UUID quoteId, UUID loanId, Instant submittedAt, Instant cancelledAt,
                           long principalPaise, int months, String status,
                           @JsonInclude(JsonInclude.Include.NON_NULL) String sandboxDisbursementStatus) {}
    public record Overview(Long approvedLimitPaise, Long availablePaise, long reservedPaise,
                           long outstandingPrincipalPaise, boolean hasExposure, List<Activity> history) {}
    public record Detail(UUID loanId, UUID applicationId, Instant activatedAt, LocalDate asOf,
                         long outstandingPrincipalPaise, long remainingRepaymentPaise, List<Installment> schedule,
                         UUID pendingPaymentId, UUID lastPaymentId, boolean closed,
                         @JsonInclude(JsonInclude.Include.NON_NULL) String sandboxDisbursementStatus) {}
    public record Installment(int number, LocalDate dueDate, long amountPaise, long principalPaise,
                              long interestPaise, @JsonInclude(JsonInclude.Include.NON_NULL) Boolean paid) {}
    private record Exposure(long reserved, long outstanding, boolean held) {}

    @GetMapping
    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public ResponseEntity<Overview> overview(@AuthenticationPrincipal UUID owner) {
        Long limit = eligibility.currentApprovedLimit(owner);
        var exposure = jdbc.sql("""
                select case when l.id is null then q.principal_paise else 0 end as reserved,
                       coalesce((select sum(i.principal_paise) from loan_installments i
                                 where i.loan_id = l.id %s), 0) as outstanding
                from loan_reservations r
                join loan_applications a on (a.profile_id, a.id) = (r.profile_id, r.application_id)
                join loan_quotations q on (q.profile_id, q.id) = (a.profile_id, a.quote_id)
                left join synthetic_loans l on (l.profile_id, l.application_id) = (a.profile_id, a.id)
                where r.profile_id = ?
                """.formatted(payments ? "and not " + SETTLED : "")).param(owner)
                .query((rs, row) -> new Exposure(rs.getLong(1), rs.getLong(2), true))
                .optional().orElse(new Exposure(0, 0, false));
        var history = jdbc.sql("""
                select a.id, a.quote_id, a.submitted_at, q.principal_paise, q.tenure_months, l.id as loan_id, c.cancelled_at,
                       %s as payout_state, case %s when l.id is not null then 'active'
                            when c.application_id is not null then 'cancelled' else 'submitted' end as status
                from loan_applications a
                join loan_quotations q on (q.profile_id, q.id) = (a.profile_id, a.quote_id)
                left join synthetic_loans l on (l.profile_id, l.application_id) = (a.profile_id, a.id)
                left join synthetic_loan_cancellations c on (c.profile_id, c.application_id) = (a.profile_id, a.id)
                %s
                where a.profile_id = ? order by a.submitted_at desc, a.id desc
                """.formatted(payoutFixture ? "d.state" : "null", payments
                        ? "when exists(select from synthetic_loan_closures cc where cc.loan_id = l.id) then 'closed'"
                        : "", payoutFixture ? """
                        left join cashfree_sandbox_disbursements d
                          on (d.profile_id,d.application_id) = (a.profile_id,a.id)
                        """ : "")).param(owner).query((rs, row) -> {
            var cancelledAt = rs.getObject("cancelled_at", OffsetDateTime.class);
            return new Activity(rs.getObject("id", UUID.class), rs.getObject("quote_id", UUID.class), rs.getObject("loan_id", UUID.class),
                    rs.getObject("submitted_at", OffsetDateTime.class).toInstant(),
                    cancelledAt == null ? null : cancelledAt.toInstant(),
                    rs.getLong("principal_paise"), rs.getInt("tenure_months"), rs.getString("status"),
                    sandboxStatus(rs.getString("payout_state")));
        }).list();
        Long available = limit == null ? null : Math.max(0, limit - exposure.reserved - exposure.outstanding);
        return result(new Overview(limit, available, exposure.reserved, exposure.outstanding, exposure.held, history));
    }

    static String sandboxStatus(String state) {
        if (state == null) return null;
        return switch (state) {
            case "confirmed" -> "successful";
            case "failed", "rejected" -> "failed";
            case "reversed" -> "reversed";
            default -> "pending";
        };
    }

    @GetMapping("/{loanId}")
    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public ResponseEntity<Detail> detail(@AuthenticationPrincipal UUID owner, @PathVariable UUID loanId) {
        record Activation(UUID applicationId, Instant activatedAt) {}
        var loan = jdbc.sql("select application_id, activated_at from synthetic_loans where profile_id = ? and id = ?")
                .params(owner, loanId).query((rs, row) -> new Activation(rs.getObject(1, UUID.class),
                        rs.getObject(2, OffsetDateTime.class).toInstant())).optional()
                .orElse(null);
        if (loan == null) return ResponseEntity.notFound().cacheControl(PRIVATE).build();
        var schedule = jdbc.sql("""
                select i.number, i.due_date, i.total_paise, i.principal_paise, i.interest_paise, %s as paid
                from loan_installments i join synthetic_loans l on l.id = i.loan_id
                where l.profile_id = ? and l.id = ? order by i.number
                """.formatted(payments ? SETTLED : "false")).params(owner, loanId)
                .query((rs, row) -> new Installment(rs.getInt(1), rs.getObject(2, LocalDate.class), rs.getLong(3),
                        rs.getLong(4), rs.getLong(5), payments ? rs.getBoolean(6) : null)).list();
        if (schedule.isEmpty()) throw new IllegalStateException("Missing persisted loan schedule");
        record Attempt(UUID id, String status) {}
        var latest = payments ? jdbc.sql("""
                select id, status from synthetic_payment_attempts where profile_id = ? and loan_id = ?
                order by (status = 'pending') desc, created_at desc, id desc limit 1
                """).params(owner, loanId).query((rs, row) -> new Attempt(rs.getObject(1, UUID.class), rs.getString(2)))
                .optional().orElse(null) : null;
        var unpaid = schedule.stream().filter(installment -> !Boolean.TRUE.equals(installment.paid())).toList();
        String payoutState = payoutFixture ? jdbc.sql("""
                select state from cashfree_sandbox_disbursements where profile_id = ? and application_id = ?
                """).params(owner, loan.applicationId).query(String.class).optional().orElse(null) : null;
        return result(new Detail(loanId, loan.applicationId, loan.activatedAt, LocalDate.now(KOLKATA),
                unpaid.stream().mapToLong(Installment::principalPaise).sum(),
                unpaid.stream().mapToLong(Installment::amountPaise).sum(), schedule,
                latest != null && latest.status.equals("pending") ? latest.id : null,
                latest == null ? null : latest.id, unpaid.isEmpty(), sandboxStatus(payoutState)));
    }

    private static <T> ResponseEntity<T> result(T body) {
        return ResponseEntity.ok().cacheControl(PRIVATE).body(body);
    }
}
