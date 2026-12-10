package com.etfloans.backend.controller;

import com.etfloans.backend.dto.ErrorResponse;
import com.fasterxml.jackson.databind.JsonNode;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Profile;
import org.springframework.dao.DataAccessException;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

import java.sql.SQLException;
import java.time.Instant;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.util.List;
import java.util.UUID;
import java.util.function.Supplier;

@RestController
@RequestMapping("/api/borrower")
@Profile("local & !test & !prod & !production")
@ConditionalOnProperty(name = "etf.payments.synthetic-enabled", havingValue = "true")
public class BorrowerPaymentController {
    private static final CacheControl PRIVATE = CacheControl.noStore().cachePrivate();
    private static final String PAYMENTS = "/loans/servicing/{loan}/payments";
    private static final String DELETION = "/account/deletion-requests";
    private final JdbcClient jdbc;

    public BorrowerPaymentController(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    record Payment(UUID id, String status, int number, LocalDate dueDate, long amountPaise,
                   long principalPaise, long interestPaise, Instant createdAt, Instant resolvedAt, boolean closedLoan) {}
    record Notice(UUID id, String kind, Instant createdAt, Instant readAt, Long approvedLimitPaise) {}
    record Deletion(UUID id, Instant requestedAt, Instant cancelledAt) {}
    record DeletionRequest(String confirmation) {}
    record ReadStatus(Instant readAt) {}

    @PostMapping(PAYMENTS)
    @Transactional
    ResponseEntity<Payment> start(@AuthenticationPrincipal UUID owner, @PathVariable UUID loan,
            @RequestHeader("Idempotency-Key") UUID key, @RequestBody JsonNode request) {
        var number = request.path("installmentNumber");
        var scenario = request.path("scenario");
        if (!request.isObject() || request.size() != 2 || !number.isIntegralNumber()
                || !number.canConvertToInt() || number.intValue() < 1 || number.intValue() > Short.MAX_VALUE
                || !scenario.isTextual()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Choose a synthetic outcome and an installment.");
        }
        UUID id = command(() -> jdbc.sql("select public.be08_start_payment(?, ?, ?, ?, ?)")
                .params(owner, loan, number.shortValue(), key, scenario.textValue()).query(UUID.class).single(),
                "The installment or request changed. Refresh the loan before trying again.");
        return payment(owner, loan, id);
    }

    @GetMapping(PAYMENTS + "/{id}")
    ResponseEntity<Payment> payment(@AuthenticationPrincipal UUID owner, @PathVariable UUID loan, @PathVariable UUID id) {
        return result(jdbc.sql("""
                select p.id, p.status, i.number, i.due_date, i.total_paise, i.principal_paise, i.interest_paise,
                       p.created_at, p.resolved_at,
                       exists(select from synthetic_loan_closures c where c.loan_id = p.loan_id and c.final_payment_id = p.id)
                from synthetic_payment_attempts p
                join loan_installments i on (i.loan_id, i.number) = (p.loan_id, p.installment_number)
                where p.profile_id = ? and p.loan_id = ? and p.id = ?
                """).params(owner, loan, id).query((rs, row) -> new Payment(rs.getObject(1, UUID.class),
                rs.getString(2), rs.getInt(3), rs.getObject(4, LocalDate.class), rs.getLong(5), rs.getLong(6),
                rs.getLong(7), instant(rs.getObject(8, OffsetDateTime.class)), instant(rs.getObject(9, OffsetDateTime.class)),
                rs.getBoolean(10))).optional().orElseThrow(BorrowerPaymentController::missing));
    }

    @GetMapping("/notifications")
    ResponseEntity<List<Notice>> notifications(@AuthenticationPrincipal UUID owner,
            @RequestParam(defaultValue = "false") boolean includePushEvents) {
        return result(jdbc.sql("""
                select n.id, n.kind, n.created_at, n.read_at, a.approved_limit_paise
                from borrower_notifications n
                left join eligibility_assessments a on n.kind = 'eligibility_ready'
                    and a.profile_id = n.user_id and a.id = n.source_id
                where n.user_id = ? and (? or n.kind in
                    ('eligibility_ready','payment_succeeded','payment_failed','payment_pending','loan_closed'))
                order by n.created_at desc, n.id desc
                """).params(owner, includePushEvents).query((rs, row) -> new Notice(rs.getObject(1, UUID.class), rs.getString(2),
                instant(rs.getObject(3, OffsetDateTime.class)), instant(rs.getObject(4, OffsetDateTime.class)),
                rs.getObject(5, Long.class))).list());
    }

    @PutMapping("/notifications/{id}/read")
    ResponseEntity<ReadStatus> markRead(@AuthenticationPrincipal UUID owner, @PathVariable UUID id) {
        var timestamp = jdbc.sql("select public.be08_mark_notification_read(?, ?)")
                .params(owner, id).query(OffsetDateTime.class).optional().orElseThrow(BorrowerPaymentController::missing);
        return result(new ReadStatus(timestamp.toInstant()));
    }

    @GetMapping(DELETION)
    ResponseEntity<List<Deletion>> deletionRequests(@AuthenticationPrincipal UUID owner) {
        return result(jdbc.sql("""
                select id, requested_at, cancelled_at from account_deletion_requests
                where user_id = ? and cancelled_at is null order by requested_at desc
                """).param(owner).query((rs, row) -> new Deletion(rs.getObject(1, UUID.class),
                instant(rs.getObject(2, OffsetDateTime.class)), instant(rs.getObject(3, OffsetDateTime.class)))).list());
    }

    @PostMapping(DELETION)
    @Transactional
    ResponseEntity<Deletion> requestDeletion(@AuthenticationPrincipal UUID owner, @RequestHeader("Idempotency-Key") UUID id,
                                              @RequestBody DeletionRequest request) {
        if (!"DELETE".equals(request.confirmation())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Type DELETE to confirm the request.");
        }
        return changeDeletion(owner, id, false);
    }

    @PutMapping(DELETION + "/{id}/cancel")
    @Transactional
    ResponseEntity<Deletion> cancelDeletion(@AuthenticationPrincipal UUID owner, @PathVariable UUID id) {
        return changeDeletion(owner, id, true);
    }

    private ResponseEntity<Deletion> changeDeletion(UUID owner, UUID id, boolean cancel) {
        command(() -> jdbc.sql("select public.be08_deletion_request(?, ?, ?)")
                .params(owner, id, cancel).query(UUID.class).single(),
                "Resolve any outstanding application, loan or existing deletion request first.");
        return result(jdbc.sql("""
                select id, requested_at, cancelled_at from account_deletion_requests where user_id = ? and id = ?
                """).params(owner, id).query((rs, row) -> new Deletion(rs.getObject(1, UUID.class),
                instant(rs.getObject(2, OffsetDateTime.class)), instant(rs.getObject(3, OffsetDateTime.class)))).single());
    }

    private static <T> T command(Supplier<T> call, String conflict) {
        try {
            return call.get();
        } catch (DataAccessException error) {
            if (error.getMostSpecificCause() instanceof SQLException sql && sql.getSQLState() != null) {
                switch (sql.getSQLState()) {
                    case "P0002" -> throw missing();
                    case "P0001" -> throw new ResponseStatusException(HttpStatus.CONFLICT, conflict);
                    case "22023" -> throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid synthetic request.");
                    default -> { }
                }
            }
            throw error;
        }
    }

    private static ResponseStatusException missing() {
        return new ResponseStatusException(HttpStatus.NOT_FOUND, "Record not found.");
    }

    private static Instant instant(OffsetDateTime value) {
        return value == null ? null : value.toInstant();
    }

    private static <T> ResponseEntity<T> result(T value) {
        return ResponseEntity.ok().cacheControl(PRIVATE).body(value);
    }

    @ExceptionHandler(ResponseStatusException.class)
    ResponseEntity<ErrorResponse> rejected(ResponseStatusException error) {
        return ResponseEntity.status(error.getStatusCode()).cacheControl(PRIVATE).body(new ErrorResponse(error.getReason()));
    }
}
