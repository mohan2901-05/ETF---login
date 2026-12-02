package com.etfloans.backend.service;

import com.etfloans.backend.service.EligibilityService.CurrentOffer;
import com.etfloans.backend.service.VerificationProvider.Kind;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Duration;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

@Service
public class BorrowerVerificationService {
    private static final Duration RETRY_WINDOW = Duration.ofMinutes(30);
    private static final int MAX_ATTEMPTS = 3;
    private static final int CONSENT_VERSION = 1;
    private static final String ATTEMPT_COLUMNS = "id, assessment_id, state, expires_at";
    private final EligibilityService eligibility;
    private final JdbcClient jdbc;
    private final VerificationProvider provider;

    BorrowerVerificationService(EligibilityService eligibility, JdbcClient jdbc,
                                ObjectProvider<VerificationProvider> providers) {
        this.eligibility = eligibility;
        this.jdbc = jdbc;
        this.provider = providers.getIfAvailable();
    }

    public record Check(String status, boolean canStart, String evidence, String maskedReference) {}
    public record Result(UUID id, String status, boolean canRetry, String lastFourDigits) {}
    public record Address(String street, String city, String state, String pin, String housing,
                          String employer, String role) {}

    private record Attempt(UUID id, UUID assessmentId, String state, OffsetDateTime expiresAt) {
        String status(OffsetDateTime now) {
            return state.equals("pending") && !now.isBefore(expiresAt) ? "failed" : state;
        }
    }

    @Transactional
    public Map<String, Check> checklist(UUID owner, UUID reference) {
        var offer = offer(owner, reference);
        var now = now();
        var checks = new LinkedHashMap<String, Check>();
        checks.put("pan", new Check("completed", false, "profile", null));
        for (var kind : Kind.values()) {
            var attempt = latest(owner, offer, kind);
            var state = attempt == null ? "pending" : attempt.status(now);
            var active = attempt != null && state.equals("pending");
            var completed = state.equals("completed");
            var mask = completed && kind == Kind.bank ? "•••• 0123" : null;
            checks.put(kind.name(), new Check(state, !active && !completed && canRetry(owner, kind, now), "synthetic", mask));
        }
        checks.put("address", new Check(address(owner) == null ? "pending" : "completed", true, "self-declared", null));
        return checks;
    }

    @Transactional
    public Result start(UUID owner, UUID reference, Kind kind, UUID key, int consentVersion) {
        var offer = offer(owner, reference);
        if (key == null || consentVersion != CONSENT_VERSION) throw error(HttpStatus.BAD_REQUEST, "Current consent is required.");
        var now = now();
        var prior = jdbc.sql("SELECT " + ATTEMPT_COLUMNS + " FROM verification_attempts"
                        + " WHERE profile_id = ? AND kind = ? AND idempotency_key = ?")
                .params(owner, kind.name(), key).query(BorrowerVerificationService::attempt).optional().orElse(null);
        if (prior != null) {
            if (!prior.assessmentId().equals(offer.assessmentId())) throw error(HttpStatus.CONFLICT, "Request already used.");
            return result(owner, kind, prior, now);
        }
        var latest = latest(owner, offer, kind);
        if (latest != null) {
            if (latest.state().equals("completed")) return result(owner, kind, latest, now);
            if (latest.status(now).equals("pending")) throw error(HttpStatus.CONFLICT, "A verification attempt is already in progress.");
        }
        if (!canRetry(owner, kind, now)) throw error(HttpStatus.TOO_MANY_REQUESTS, "Try again after the retry window.");
        var expiry = now.plusMinutes(5);
        var offerExpiry = offer.expiresAt().atOffset(ZoneOffset.UTC);
        if (offerExpiry.isBefore(expiry)) expiry = offerExpiry;
        if (!expiry.isAfter(now)) throw error(HttpStatus.GONE, "This offer expired.");
        var attempt = new Attempt(UUID.randomUUID(), offer.assessmentId(), "pending", expiry);
        jdbc.sql("""
                INSERT INTO verification_attempts
                    (id, profile_id, financial_revision, assessment_id, kind, state, idempotency_key,
                    consent_version, consented_at, created_at, expires_at, synthetic)
                VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?, ?, ?, true)
                """).params(attempt.id(), owner, offer.revision(), offer.assessmentId(), kind.name(), key,
                        consentVersion, now, now, expiry).update();
        if (kind != Kind.face) attempt = finish(owner, kind, attempt, now);
        return result(owner, kind, attempt, now);
    }

    @Transactional
    public Result completeFace(UUID owner, UUID reference, UUID id) {
        var offer = offer(owner, reference);
        var attempt = jdbc.sql("SELECT " + ATTEMPT_COLUMNS + " FROM verification_attempts"
                        + " WHERE profile_id = ? AND assessment_id = ? AND kind = 'face' AND id = ?")
                .params(owner, offer.assessmentId(), id).query(BorrowerVerificationService::attempt).optional()
                .orElseThrow(() -> error(HttpStatus.NOT_FOUND, "Verification attempt not found."));
        var now = now();
        if (attempt.status(now).equals("pending")) attempt = finish(owner, Kind.face, attempt, now);
        return result(owner, Kind.face, attempt, now);
    }

    @Transactional
    public Result readAadhaar(UUID owner, UUID reference) {
        var offer = offer(owner, reference);
        var attempt = latest(owner, offer, Kind.aadhaar);
        var now = now();
        return attempt == null ? new Result(null, "pending", canRetry(owner, Kind.aadhaar, now), null)
                : result(owner, Kind.aadhaar, attempt, now);
    }

    @Transactional
    public Address readAddress(UUID owner, UUID reference) {
        offer(owner, reference);
        return address(owner);
    }

    @Transactional
    public void saveAddress(UUID owner, UUID reference, Address address) {
        offer(owner, reference);
        if (address.equals(address(owner))) return;
        jdbc.sql("""
                UPDATE borrower_profiles SET address_street = ?, address_city = ?, address_state = ?,
                    address_pin = ?, address_housing = ?, employer_name = ?, employment_role = ?, address_submitted_at = ?
                WHERE user_id = ?
                """).params(address.street(), address.city(), address.state(), address.pin(), address.housing(),
                        address.employer(), address.role(), now(), owner).update();
    }

    private Address address(UUID owner) {
        return jdbc.sql("""
                SELECT address_street, address_city, address_state, address_pin, address_housing, employer_name, employment_role
                FROM borrower_profiles WHERE user_id = ? AND address_submitted_at IS NOT NULL
                """).param(owner).query((row, index) -> new Address(row.getString(1), row.getString(2), row.getString(3),
                        row.getString(4), row.getString(5), row.getString(6), row.getString(7))).optional().orElse(null);
    }

    private Attempt finish(UUID owner, Kind kind, Attempt attempt, OffsetDateTime now) {
        boolean success;
        try {
            success = provider.complete(kind, attempt.id());
        } catch (RuntimeException failure) {
            success = false;
        }
        var state = success ? "completed" : "failed";
        jdbc.sql("UPDATE verification_attempts SET state = ?, completed_at = ? WHERE profile_id = ? AND id = ? AND state = 'pending'")
                .params(state, now, owner, attempt.id()).update();
        return new Attempt(attempt.id(), attempt.assessmentId(), state, attempt.expiresAt());
    }

    private Attempt latest(UUID owner, CurrentOffer offer, Kind kind) {
        return jdbc.sql("SELECT " + ATTEMPT_COLUMNS + " FROM verification_attempts"
                        + " WHERE profile_id = ? AND assessment_id = ? AND kind = ? ORDER BY created_at DESC, id DESC LIMIT 1")
                .params(owner, offer.assessmentId(), kind.name()).query(BorrowerVerificationService::attempt).optional().orElse(null);
    }

    private static Attempt attempt(ResultSet row, int index) throws SQLException {
        return new Attempt(row.getObject(1, UUID.class), row.getObject(2, UUID.class), row.getString(3),
                row.getObject(4, OffsetDateTime.class));
    }

    private boolean canRetry(UUID owner, Kind kind, OffsetDateTime now) {
        return jdbc.sql("SELECT count(*) FROM verification_attempts WHERE profile_id = ? AND kind = ? AND created_at > ?")
                .params(owner, kind.name(), now.minus(RETRY_WINDOW)).query(Integer.class).single() < MAX_ATTEMPTS;
    }

    private Result result(UUID owner, Kind kind, Attempt attempt, OffsetDateTime now) {
        var state = attempt.status(now);
        var suffix = kind == Kind.aadhaar && state.equals("completed") ? "0000" : null;
        return new Result(attempt.id(), state, state.equals("failed") && canRetry(owner, kind, now), suffix);
    }

    private CurrentOffer offer(UUID owner, UUID reference) {
        if (provider == null || !provider.synthetic()) {
            throw error(HttpStatus.SERVICE_UNAVAILABLE, "Verification is unavailable.");
        }
        // This locks the borrower profile for the full transaction, serializing attempts and profile writes.
        var offer = eligibility.lockedOffer(owner, reference);
        if (!offer.synthetic()) throw error(HttpStatus.SERVICE_UNAVAILABLE, "Verification is unavailable.");
        return offer;
    }

    private static OffsetDateTime now() {
        return OffsetDateTime.now(ZoneOffset.UTC).truncatedTo(ChronoUnit.MICROS);
    }

    private static ResponseStatusException error(HttpStatus status, String message) {
        return new ResponseStatusException(status, message);
    }
}
