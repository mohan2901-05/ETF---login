package com.etfloans.backend.service;

import org.junit.jupiter.api.Test;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Base64;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

import static org.junit.jupiter.api.Assertions.*;

class CashfreePayoutWebhookSignatureTests {
    @Test
    void requiresFreshAuthenticRawBytes() throws Exception {
        var now = Instant.parse("2026-12-09T12:00:00Z");
        var timestamp = Long.toString(now.toEpochMilli());
        var body = "{\"transfer_amount\":1.00}".getBytes(StandardCharsets.UTF_8);
        String secret = "sandbox-test-secret";
        var mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        mac.update(timestamp.getBytes(StandardCharsets.US_ASCII));
        var signature = Base64.getEncoder().encodeToString(mac.doFinal(body));
        assertTrue(CashfreePayoutWebhookSignature.matches(body, timestamp, signature, secret, now));
        assertFalse(CashfreePayoutWebhookSignature.matches(body, timestamp, signature, secret, now.plusSeconds(301)));
        assertFalse(CashfreePayoutWebhookSignature.matches(body, timestamp, signature, secret, now.minusSeconds(301)));
        assertFalse(CashfreePayoutWebhookSignature.matches(body, timestamp, signature, "other-secret", now));
        assertFalse(CashfreePayoutWebhookSignature.matches(body, timestamp, "invalid", secret, now));
        assertFalse(CashfreePayoutWebhookSignature.matches("{\"transfer_amount\":1}".getBytes(StandardCharsets.UTF_8),
                timestamp, signature, secret, now));
    }
}
