package com.etfloans.backend.dto;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

public final class LoanAcceptanceDtos {
    private LoanAcceptanceDtos() {}

    public record Documents(String version, String kfsSha256, String agreementSha256,
                            BigDecimal aprPercent, boolean verificationComplete) {}

    public record Consent(boolean accepted, String version, String kfsSha256, String agreementSha256) {}

    public record Application(UUID reference, UUID quoteId, long principalPaise, int months,
                              String status, Instant submittedAt) {}
}
