package com.etfloans.backend.service;

import com.etfloans.backend.config.ProviderSettings.Timeouts;
import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Base64;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.regex.Pattern;

public final class TwilioVerifyOtpProvider implements OtpDeliveryProvider {
    private static final Logger LOG = LoggerFactory.getLogger(TwilioVerifyOtpProvider.class);
    private static final URI VERIFY_API = URI.create("https://verify.twilio.com");
    private static final Pattern VERIFICATION_SID = Pattern.compile("VE[0-9a-fA-F]{32}");
    private static final Pattern INDIAN_MOBILE = Pattern.compile("[6-9][0-9]{9}");
    private static final Pattern SIX_DIGITS = Pattern.compile("[0-9]{6}");
    private final String accountSid;
    private final String serviceSid;
    private final String trialRecipient;
    private final String authorization;
    private final URI endpoint;
    private final HttpClient client;
    private final Duration requestTimeout;
    private final ObjectMapper mapper;

    public TwilioVerifyOtpProvider(String accountSid, String keySid, String secret, String serviceSid,
                                   String trialRecipient, Timeouts timeouts, ObjectMapper mapper) {
        this(accountSid, keySid, secret, serviceSid, trialRecipient, timeouts.request(), mapper,
                HttpClient.newBuilder().connectTimeout(timeouts.connect())
                        .followRedirects(HttpClient.Redirect.NEVER).build());
    }

    TwilioVerifyOtpProvider(String accountSid, String keySid, String secret, String serviceSid,
                            String trialRecipient, Duration requestTimeout, ObjectMapper mapper, HttpClient client) {
        this.accountSid = accountSid;
        this.serviceSid = serviceSid;
        this.trialRecipient = trialRecipient;
        this.authorization = "Basic " + Base64.getEncoder()
                .encodeToString((keySid + ":" + secret).getBytes(StandardCharsets.US_ASCII));
        this.endpoint = VERIFY_API.resolve("/v2/Services/" + serviceSid + "/");
        this.client = client;
        this.requestTimeout = requestTimeout;
        this.mapper = mapper;
    }

    @Override
    public String name() {
        return "twilio-verify";
    }

    @Override
    public boolean canSendTo(String mobileNumber) {
        String recipient = e164(mobileNumber);
        return trialRecipient == null || trialRecipient.equals(recipient);
    }

    @Override
    public Verification start(String mobileNumber) {
        String recipient = authorizedRecipient(mobileNumber);
        var response = post("Verifications", "To=" + encode(recipient) + "&Channel=sms");
        checkHttpStatus(response, false);
        JsonNode body = json(response);
        String reference = body.path("sid").asText();
        JsonNode sends = body.path("send_code_attempts");
        if (!matches(body, recipient, reference) || !"pending".equals(body.path("status").asText())
                || !sends.isArray() || sends.isEmpty()) {
            throw unavailable();
        }
        return new Verification(reference, sends.size() == 1);
    }

    @Override
    public Check check(String mobileNumber, String reference, String code) {
        String recipient = authorizedRecipient(mobileNumber);
        if (reference == null || !VERIFICATION_SID.matcher(reference).matches()
                || code == null || !SIX_DIGITS.matcher(code).matches()) {
            return Check.INCORRECT;
        }
        var response = post("VerificationCheck", "VerificationSid=" + encode(reference) + "&Code=" + encode(code));
        if (response.statusCode() == 404) {
            return Check.EXPIRED;
        }
        if (response.statusCode() == 429 && errorCode(response) == 60202) {
            return Check.ATTEMPTS_EXHAUSTED;
        }
        checkHttpStatus(response, true);
        JsonNode body = json(response);
        if (!matches(body, recipient, reference)) {
            throw unavailable();
        }
        return switch (body.path("status").asText()) {
            case "approved" -> Check.APPROVED;
            case "pending" -> Check.INCORRECT;
            case "max_attempts_reached" -> Check.ATTEMPTS_EXHAUSTED;
            case "expired", "canceled", "deleted", "failed" -> Check.EXPIRED;
            default -> throw unavailable();
        };
    }

    private boolean matches(JsonNode body, String recipient, String reference) {
        return VERIFICATION_SID.matcher(reference).matches() && reference.equals(body.path("sid").asText())
                && accountSid.equals(body.path("account_sid").asText())
                && serviceSid.equals(body.path("service_sid").asText())
                && recipient.equals(body.path("to").asText())
                && "sms".equals(body.path("channel").asText());
    }

    private void checkHttpStatus(HttpResponse<String> response, boolean checking) {
        int status = response.statusCode();
        if (status >= 200 && status < 300) {
            return;
        }
        int code = errorCode(response);
        if (status == 429 || code == 60203 || code == 60212 || code == 60245) {
            long retry = response.headers().firstValue("Retry-After").filter(value -> value.matches("[0-9]{1,9}"))
                    .map(Long::parseLong).filter(value -> value > 0).orElse(code == 60203 ? 600L : 30L);
            throw new RateLimitExceededException(retry);
        }
        if (status == 401 || status == 403) {
            LOG.warn("Twilio Verify rejected the configured API access (HTTP {}).", status);
        } else {
            LOG.warn("Twilio Verify {} request failed (HTTP {}).", checking ? "check" : "send", status);
        }
        throw unavailable();
    }

    private HttpResponse<String> post(String path, String form) {
        var request = HttpRequest.newBuilder(endpoint.resolve(path)).timeout(requestTimeout)
                .header("Authorization", authorization)
                .header("Accept", "application/json")
                .header("Content-Type", "application/x-www-form-urlencoded")
                .POST(HttpRequest.BodyPublishers.ofString(form))
                .build();
        var result = client.sendAsync(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        try {
            return result.get(requestTimeout.toMillis(), TimeUnit.MILLISECONDS);
        } catch (InterruptedException error) {
            result.cancel(true);
            Thread.currentThread().interrupt();
            throw unavailable();
        } catch (ExecutionException | TimeoutException error) {
            result.cancel(true);
            throw unavailable();
        }
    }

    private JsonNode json(HttpResponse<String> response) {
        try {
            JsonNode body = mapper.readTree(response.body());
            if (body != null && body.isObject()) {
                return body;
            }
        } catch (JsonProcessingException ignored) {
            // Provider responses can contain sensitive values, including in parse errors.
        }
        throw unavailable();
    }

    private int errorCode(HttpResponse<String> response) {
        try {
            return json(response).path("code").asInt();
        } catch (OtpProviderUnavailableException ignored) {
            return 0;
        }
    }

    private String authorizedRecipient(String mobileNumber) {
        if (!canSendTo(mobileNumber)) {
            throw unavailable();
        }
        return e164(mobileNumber);
    }

    private static String e164(String mobileNumber) {
        if (mobileNumber == null || !INDIAN_MOBILE.matcher(mobileNumber).matches()) {
            throw new IllegalArgumentException("Enter a valid 10-digit mobile number");
        }
        return "+91" + mobileNumber;
    }

    private static String encode(String field) {
        return URLEncoder.encode(field, StandardCharsets.UTF_8);
    }

    private static OtpProviderUnavailableException unavailable() {
        return new OtpProviderUnavailableException();
    }
}
