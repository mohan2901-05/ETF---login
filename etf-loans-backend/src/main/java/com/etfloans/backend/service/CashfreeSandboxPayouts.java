package com.etfloans.backend.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.DeserializationFeature;

import java.io.IOException;
import java.math.BigDecimal;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeParseException;
import java.util.Map;
import java.util.Set;

/** Cashfree's documented bank-success fixture. No borrower banking data enters this client. */
public final class CashfreeSandboxPayouts {
    private static final String HOST = "https://sandbox.cashfree.com/payout";
    private static final String PREFIX = "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_PAYOUTS_";
    private static final Map<String, String> INSTRUMENT = Map.of(
            "bank_account_number", "000890289871772", "bank_ifsc", "SCBL0036078");
    private static final Set<String> PENDING = Set.of("RECEIVED", "PENDING", "QUEUED", "APPROVAL_PENDING", "VALIDATION_PENDING");
    private final ObjectMapper json = new ObjectMapper().enable(DeserializationFeature.USE_BIG_DECIMAL_FOR_FLOATS);
    private final HttpClient http;
    private final String clientId;
    private final String clientSecret;

    public CashfreeSandboxPayouts() {
        this(sandboxHttpClient(), credential("CLIENT_ID"), credential("CLIENT_SECRET"));
    }

    CashfreeSandboxPayouts(HttpClient http, String clientId, String clientSecret) {
        this.http = http;
        this.clientId = clientId;
        this.clientSecret = clientSecret;
    }

    private static HttpClient sandboxHttpClient() {
        if (!"provider-sandbox".equals(System.getenv("ETF_PROVIDERS_MODE"))
                || !"true".equals(System.getenv(PREFIX + "ENABLED"))) {
            throw new IllegalStateException("Cashfree Payouts sandbox selection is required");
        }
        return HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3))
                .followRedirects(HttpClient.Redirect.NEVER).build();
    }

    public void ensureBeneficiary(String id) throws IOException {
        requireReference(id);
        String lookup = "/beneficiary?beneficiary_id=" + id;
        var existing = request(lookup, null);
        if (existing.httpStatus == 404 && existing.body.path("code").asText().equals("beneficiary_not_found")) {
            request("/beneficiary", Map.of("beneficiary_id", id, "beneficiary_name", "Sandbox Borrower",
                    "beneficiary_instrument_details", INSTRUMENT));
            existing = request(lookup, null);
        }
        var instrument = existing.body.path("beneficiary_instrument_details");
        if (existing.httpStatus != 200 || !existing.body.path("beneficiary_id").asText().equals(id)
                || !existing.body.path("beneficiary_status").asText().equals("VERIFIED")
                || !INSTRUMENT.get("bank_account_number").equals(instrument.path("bank_account_number").asText())
                || !INSTRUMENT.get("bank_ifsc").equals(instrument.path("bank_ifsc").asText())) {
            throw new IOException("Sandbox beneficiary could not be verified (HTTP " + existing.httpStatus + ")");
        }
    }

    public int submit(String transferId, String beneficiaryId, long amountPaise) throws IOException {
        requireReference(transferId);
        requireReference(beneficiaryId);
        if (amountPaise < 100) throw new IllegalArgumentException("Invalid sandbox payout amount");
        return request("/transfers", Map.of("transfer_id", transferId, "transfer_amount", BigDecimal.valueOf(amountPaise, 2),
                "transfer_currency", "INR", "transfer_mode", "banktransfer",
                "beneficiary_details", Map.of("beneficiary_id", beneficiaryId))).httpStatus;
    }

    public record Status(String state, String providerId, String status, String code, Instant updatedAt) {}

    public Status lookup(String transferId, String beneficiaryId, long amountPaise) throws IOException {
        requireReference(transferId);
        var response = request("/transfers?transfer_id=" + transferId, null);
        if (response.httpStatus != 200) throw new IOException("Transfer status unavailable (HTTP " + response.httpStatus + ")");
        return parseStatus(response.body, transferId, beneficiaryId, amountPaise);
    }

    static Status parseStatus(JsonNode body, String transferId, String beneficiaryId, long amountPaise) throws IOException {
        var amount = body.path("transfer_amount");
        String providerId = body.path("cf_transfer_id").asText();
        if (!transferId.equals(body.path("transfer_id").asText())) throw new IOException("Transfer reference mismatch");
        if (!providerId.matches("[A-Za-z0-9_-]{1,80}")) throw new IOException("Provider reference missing or invalid");
        if (!beneficiaryId.equals(body.path("beneficiary_details").path("beneficiary_id").asText())) {
            throw new IOException("Transfer beneficiary mismatch or missing from status");
        }
        if (!amount.isNumber()) throw new IOException("Transfer amount is not numeric in status");
        if (amount.decimalValue().compareTo(BigDecimal.valueOf(amountPaise, 2)) != 0) throw new IOException("Transfer amount mismatch");
        if (body.has("transfer_currency") && !"INR".equals(body.path("transfer_currency").asText())) {
            throw new IOException("Transfer currency mismatch");
        }
        String status = token(body.path("status").asText());
        String code = token(body.path("status_code").asText());
        String state = switch (status) {
            case "SUCCESS" -> "COMPLETED".equals(code) ? "confirmed" : "pending";
            case "FAILED" -> "failed";
            case "REJECTED", "MANUALLY_REJECTED" -> "DUPLICATE_TRANSFER".equals(code) ? "uncertain" : "rejected";
            case "REVERSED" -> "reversed";
            default -> PENDING.contains(status) ? "pending" : "uncertain";
        };
        String updated = body.path("updated_on").asText();
        try {
            // Sandbox responses also return offsetless ISO values. Keep their wall-clock order;
            // this marker is used only for provider result ordering, never for financial dates.
            Instant version = updated.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\\.[0-9]{1,9})?")
                    ? LocalDateTime.parse(updated).toInstant(ZoneOffset.UTC) : Instant.parse(updated);
            return new Status(state, providerId, status, code, version);
        } catch (DateTimeParseException invalid) {
            throw new IOException("Transfer status has an unsupported timestamp format");
        }
    }

    private record Reply(int httpStatus, JsonNode body) {}

    private Reply request(String path, Map<String, ?> body) throws IOException {
        var request = HttpRequest.newBuilder(URI.create(HOST + path)).timeout(Duration.ofSeconds(10))
                .header("x-client-id", clientId).header("x-client-secret", clientSecret)
                .header("x-api-version", "2024-01-01");
        if (body != null) request.header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)));
        try {
            var response = http.send(request.build(), HttpResponse.BodyHandlers.ofString());
            JsonNode parsed;
            try { parsed = json.readTree(response.body()); }
            catch (IOException invalid) { parsed = null; }
            return new Reply(response.statusCode(), parsed == null ? json.createObjectNode() : parsed);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new IOException("Sandbox request interrupted");
        } catch (IOException failure) {
            throw new IOException("Sandbox request transport failed");
        }
    }

    private static String credential(String name) {
        String value = System.getenv(PREFIX + name);
        if (value == null || !value.matches("[!-~]{1,512}")) throw new IllegalStateException("Sandbox credential missing");
        return value;
    }

    private static void requireReference(String value) {
        if (!value.matches("[A-Za-z0-9_]{1,50}")) throw new IllegalArgumentException("Invalid provider reference");
    }

    private static String token(String value) {
        return value.matches("[A-Z][A-Z0-9_]{0,79}") ? value : "UNKNOWN";
    }
}
