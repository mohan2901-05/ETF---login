package com.etfloans.backend.service;

import com.etfloans.backend.config.AuthenticationEnvironment;
import com.etfloans.backend.dto.LoanAcceptanceDtos.*;
import com.etfloans.backend.repository.BorrowerProfileRepository;
import com.etfloans.backend.repository.LoanAcceptanceRepository;
import com.etfloans.backend.repository.LoanAcceptanceRepository.Artifact;
import com.etfloans.backend.repository.LoanQuotationRepository;
import jakarta.annotation.PostConstruct;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Profile;
import org.springframework.core.env.Environment;
import org.springframework.http.HttpStatus;
import org.springframework.dao.DataAccessException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.sql.SQLException;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.HexFormat;
import java.util.Optional;
import java.util.UUID;

@Service
@Transactional
@Profile({"local & !test & !prod & !production", "test & !local & !prod & !production"})
@ConditionalOnProperty(name = "etf.loan-acceptance.synthetic-enabled", havingValue = "true")
public class LoanAcceptanceService {
    static final String POLICY_VERSION = "synthetic-kfs-agreement-v1";
    private static final ZoneId PROCEEDS_ZONE = ZoneId.of("Asia/Kolkata");
    private static final HexFormat HEX = HexFormat.of();
    private final BorrowerProfileRepository profiles;
    private final LoanQuotationRepository quotations;
    private final LoanQuotationService loans;
    private final BorrowerVerificationService verification;
    private final LoanAcceptanceRepository acceptance;
    private final Environment environment;
    @Value("${etf.loan-servicing.synthetic-enabled:false}")
    private boolean servicing;
    @Value("${etf.payments.synthetic-enabled:false}")
    private boolean payments;
    @Value("${etf.local.source-rollback-enabled:false}")
    private boolean sourceRollback;
    @Value("${etf.payouts.sandbox-servicing-enabled:false}")
    private boolean payoutFixture;

    public LoanAcceptanceService(BorrowerProfileRepository profiles, LoanQuotationRepository quotations,
                                 LoanQuotationService loans, BorrowerVerificationService verification,
                                 LoanAcceptanceRepository acceptance, Environment environment) {
        this.profiles = profiles;
        this.quotations = quotations;
        this.loans = loans;
        this.verification = verification;
        this.acceptance = acceptance;
        this.environment = environment;
    }

    @PostConstruct
    void requireIsolatedDatabase() {
        if (payoutFixture) acceptance.requirePaymentsDatabase(AuthenticationEnvironment.PAYOUT_FIXTURE_PORT, true);
        else if (AuthenticationEnvironment.isPushFixture(environment)) acceptance.requirePushFixture();
        else if (payments) acceptance.requirePaymentsDatabase(AuthenticationEnvironment.paymentsDatabasePort(sourceRollback));
        else acceptance.requireIsolatedDatabase(servicing);
    }

    public Documents documents(UUID owner, UUID quoteId) {
        var historical = acceptance.byQuote(owner, quoteId);
        if (historical.isPresent()) return manifest(storedDocuments(owner, quoteId), true);
        var quote = loans.get(owner, quoteId);
        var artifact = acceptance.documents(owner, quoteId).orElseGet(() -> {
            var createdAt = quotations.createdAt(owner, quoteId);
            var proceedsDate = LocalDate.ofInstant(createdAt, PROCEEDS_ZONE);
            var apr = SyntheticApr.percent(proceedsDate, quote.netProceedsPaise(), quote.schedule());
            byte[] kfs = SyntheticLoanPdf.create(quote, proceedsDate, apr, POLICY_VERSION, false);
            byte[] agreement = SyntheticLoanPdf.create(quote, proceedsDate, apr, POLICY_VERSION, true);
            var generated = new Artifact(POLICY_VERSION, apr, kfs, digest(kfs), agreement, digest(agreement));
            return acceptance.insertDocuments(owner, quoteId, Instant.now(), generated)
                    ? generated : storedDocuments(owner, quoteId);
        });
        return manifest(artifact, verified(owner, quote.offerReference()));
    }

    public byte[] pdf(UUID owner, UUID quoteId, boolean agreement) {
        if (acceptance.byQuote(owner, quoteId).isEmpty()) loans.get(owner, quoteId);
        var artifact = storedDocuments(owner, quoteId);
        validateIntegrity(artifact);
        return agreement ? artifact.agreement() : artifact.kfs();
    }

    public Application submit(UUID owner, UUID quoteId, String key, Consent consent) {
        validateRequest(key, consent);
        byte[] fingerprint = digest(String.join("\n", quoteId.toString(), consent.version(),
                consent.kfsSha256(), consent.agreementSha256()).getBytes(StandardCharsets.US_ASCII));
        profiles.lockByUserId(owner).orElseThrow(LoanAcceptanceService::missing);
        var replay = acceptance.byKey(owner, key);
        if (replay.isPresent()) {
            var prior = replay.orElseThrow();
            if (MessageDigest.isEqual(prior.fingerprint(), fingerprint)) return prior.application();
            throw conflict("This idempotency key belongs to another submission.");
        }
        if (acceptance.byQuote(owner, quoteId).isPresent()) {
            throw conflict("This quote already has a submitted application.");
        }
        var quote = loans.get(owner, quoteId);
        var artifact = storedDocuments(owner, quoteId);
        validateIntegrity(artifact);
        if (!POLICY_VERSION.equals(artifact.version()) || !artifact.version().equals(consent.version())
                || !MessageDigest.isEqual(artifact.kfsHash(), HEX.parseHex(consent.kfsSha256()))
                || !MessageDigest.isEqual(artifact.agreementHash(), HEX.parseHex(consent.agreementSha256()))) {
            throw conflict("Review the current documents and give consent again.");
        }
        if (!verified(owner, quote.offerReference())) {
            throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_ENTITY, "Complete the required verification checks.");
        }
        // Recheck the authoritative clock after verification while still holding the borrower lock.
        loans.get(owner, quoteId);
        var submittedAt = Instant.now().truncatedTo(ChronoUnit.MICROS);
        if (!submittedAt.isBefore(quote.expiresAt())) {
            throw new ResponseStatusException(HttpStatus.GONE, "This quote has expired.");
        }
        if (servicing && acceptance.hasReservation(owner)) {
            throw conflict("You already have an outstanding application or loan.");
        }
        var result = new Application(UUID.randomUUID(), quoteId, quote.principalPaise(), quote.months(),
                "submitted", submittedAt);
        acceptance.insertApplication(owner, key, fingerprint, artifact.version(), result);
        if (servicing) {
            try {
                acceptance.reserve(owner, result.reference());
            } catch (DataAccessException failure) {
                if (failure.getMostSpecificCause() instanceof SQLException cause && "P0001".equals(cause.getSQLState())) {
                    throw conflict("Cancel the open deletion request before submitting a new application.");
                }
                throw failure;
            }
        }
        return result;
    }

    @Transactional(readOnly = true)
    public Application application(UUID owner, UUID reference) {
        return acceptance.byReference(owner, reference).map(LoanAcceptanceRepository.Submission::application)
                .orElseThrow(LoanAcceptanceService::missing);
    }

    @Transactional(readOnly = true)
    public Optional<Application> latest(UUID owner) {
        return acceptance.latest(owner).map(LoanAcceptanceRepository.Submission::application);
    }

    private boolean verified(UUID owner, UUID offer) {
        var checks = verification.checklist(owner, offer);
        return completed(checks.get("pan"), "profile")
                && completed(checks.get("face"), "synthetic")
                && completed(checks.get("aadhaar"), "synthetic")
                && completed(checks.get("bank"), "synthetic")
                && completed(checks.get("address"), "self-declared");
    }

    private static boolean completed(BorrowerVerificationService.Check check, String source) {
        return check != null && "completed".equals(check.status()) && source.equals(check.evidence());
    }

    private Artifact storedDocuments(UUID owner, UUID quote) {
        return acceptance.documents(owner, quote).orElseThrow(LoanAcceptanceService::missing);
    }

    private static Documents manifest(Artifact artifact, boolean verified) {
        validateIntegrity(artifact);
        return new Documents(artifact.version(), HEX.formatHex(artifact.kfsHash()),
                HEX.formatHex(artifact.agreementHash()), artifact.apr(), verified);
    }

    private static void validateIntegrity(Artifact artifact) {
        if (!MessageDigest.isEqual(digest(artifact.kfs()), artifact.kfsHash())
                || !MessageDigest.isEqual(digest(artifact.agreement()), artifact.agreementHash())) {
            throw new IllegalStateException("Persisted loan document integrity check failed");
        }
    }

    private static void validateRequest(String key, Consent consent) {
        if (key == null || !key.matches("[A-Za-z0-9_-]{1,128}") || consent == null || !consent.accepted()
                || consent.version() == null || !consent.version().matches("[A-Za-z0-9_-]{1,64}")
                || consent.kfsSha256() == null || !consent.kfsSha256().matches("[a-f0-9]{64}")
                || consent.agreementSha256() == null || !consent.agreementSha256().matches("[a-f0-9]{64}")) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Explicit document consent and an idempotency key are required.");
        }
    }

    static byte[] digest(byte[] bytes) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(bytes);
        } catch (NoSuchAlgorithmException error) {
            throw new IllegalStateException(error);
        }
    }

    private static ResponseStatusException missing() {
        return new ResponseStatusException(HttpStatus.NOT_FOUND, "Loan application or documents were not found.");
    }

    private static ResponseStatusException conflict(String message) {
        return new ResponseStatusException(HttpStatus.CONFLICT, message);
    }
}
