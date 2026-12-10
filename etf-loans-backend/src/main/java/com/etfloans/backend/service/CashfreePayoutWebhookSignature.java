package com.etfloans.backend.service;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;

/** Verifies a raw Payouts V2 delivery before it can trigger a status lookup. */
public final class CashfreePayoutWebhookSignature {
    private static final Duration MAX_SKEW = Duration.ofMinutes(5);

    private CashfreePayoutWebhookSignature() {}

    public static boolean matches(byte[] rawBody, String timestamp, String signature, String oldestActiveSecret, Instant now) {
        if (rawBody == null || rawBody.length == 0 || rawBody.length > 65_536 || timestamp == null
                || !timestamp.matches("[0-9]{10}(?:[0-9]{3})?") || signature == null
                || !signature.matches("[A-Za-z0-9+/]{43}=") || oldestActiveSecret == null || oldestActiveSecret.isBlank()) {
            return false;
        }
        long epoch = Long.parseLong(timestamp);
        var sent = timestamp.length() == 13 ? Instant.ofEpochMilli(epoch) : Instant.ofEpochSecond(epoch);
        if (Duration.between(sent, now).abs().compareTo(MAX_SKEW) > 0) return false;
        try {
            var mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(oldestActiveSecret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            mac.update(timestamp.getBytes(StandardCharsets.US_ASCII));
            return MessageDigest.isEqual(mac.doFinal(rawBody), Base64.getDecoder().decode(signature));
        } catch (GeneralSecurityException failure) {
            throw new IllegalStateException("Payout webhook signature verification unavailable", failure);
        }
    }
}
