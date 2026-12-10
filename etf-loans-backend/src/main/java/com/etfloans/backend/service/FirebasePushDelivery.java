package com.etfloans.backend.service;

import com.google.firebase.messaging.AndroidConfig;
import com.google.firebase.messaging.FirebaseMessaging;
import com.google.firebase.messaging.FirebaseMessagingException;
import com.google.firebase.messaging.Message;
import com.google.firebase.messaging.MessagingErrorCode;
import com.google.firebase.messaging.Notification;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.time.ZonedDateTime;
import java.time.Duration;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.List;

/** A single delivery attempt for a committed inbox event. Call outside database transactions. */
public final class FirebasePushDelivery {
    private static final Logger log = LoggerFactory.getLogger(FirebasePushDelivery.class);

    public enum Result { DISABLED, ACCEPTED, UNREGISTERED, RETRYABLE, FAILED }
    public record Attempt(Result result, long retryAfterSeconds) {
        Attempt(Result result) { this(result, 0); }
    }

    private final FirebaseMessaging messaging;

    public FirebasePushDelivery(FirebaseMessaging messaging) {
        this.messaging = messaging;
    }

    public boolean enabled() {
        return messaging != null;
    }

    // The existing Flutter Android client exposes FCM registration tokens.
    @SuppressWarnings("deprecation")
    public Attempt sendInboxAlert(String registrationToken) {
        if (!enabled()) return new Attempt(Result.DISABLED);
        if (registrationToken == null || registrationToken.isBlank()) return new Attempt(Result.FAILED);

        try {
            messaging.send(Message.builder()
                    .setToken(registrationToken)
                    .setAndroidConfig(AndroidConfig.builder()
                            .setRestrictedPackageName("com.example.etf_loans")
                            .setTtl(300_000)
                            .build())
                    .setNotification(Notification.builder()
                            .setTitle("ETF Loans")
                            .setBody("Open the app to check your inbox.")
                            .build())
                    .build());
            return new Attempt(Result.ACCEPTED);
        } catch (FirebaseMessagingException exception) {
            if (exception.getMessagingErrorCode() == MessagingErrorCode.UNREGISTERED) {
                return new Attempt(Result.UNREGISTERED);
            }
            var response = exception.getHttpResponse();
            if (response != null && (response.getStatusCode() == 429 || response.getStatusCode() == 503)) {
                var retryAfter = response.getHeaders().entrySet().stream()
                        .filter(entry -> entry.getKey().equalsIgnoreCase("Retry-After"))
                        .map(entry -> entry.getValue() instanceof List<?> values && !values.isEmpty()
                                ? values.get(0).toString() : entry.getValue().toString())
                        .findFirst().orElse("");
                return new Attempt(Result.RETRYABLE, retrySeconds(retryAfter));
            }
        } catch (RuntimeException exception) {
            // SDK errors may include registration or credential details.
        }
        log.warn("Firebase inbox alert delivery failed");
        return new Attempt(Result.FAILED);
    }

    private static long retrySeconds(String value) {
        try {
            return Long.parseLong(value.trim());
        } catch (NumberFormatException ignored) {
            try {
                return Duration.between(ZonedDateTime.now(),
                        ZonedDateTime.parse(value, DateTimeFormatter.RFC_1123_DATE_TIME)).getSeconds();
            } catch (DateTimeParseException invalid) {
                return 60;
            }
        }
    }
}

