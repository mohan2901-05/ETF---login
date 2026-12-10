package com.etfloans.backend.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.io.IOException;
import java.net.http.HttpClient;
import java.net.http.HttpHeaders;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Flow;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

class TwilioVerifyOtpProviderTests {
    private static final String ACCOUNT = "AC" + "a".repeat(32);
    private static final String SERVICE = "VA" + "b".repeat(32);
    private static final String KEY = "SK" + "c".repeat(32);
    private static final String REFERENCE = "VE" + "d".repeat(32);
    private static final String MOBILE = "9100000001";
    private static final String RECIPIENT = "+91" + MOBILE;
    private final HttpClient http = mock(HttpClient.class);
    private final TwilioVerifyOtpProvider provider = new TwilioVerifyOtpProvider(
            ACCOUNT, KEY, "fixture-only", SERVICE, RECIPIENT, Duration.ofMillis(250), new ObjectMapper(), http);

    @Test
    void postsSmsAndChecksByVerificationSidUsingApiKeyAndE164() throws Exception {
        respond(201, verification("pending", "[{}]"), Map.of());
        assertThat(provider.start(MOBILE)).isEqualTo(new OtpDeliveryProvider.Verification(REFERENCE, true));
        respond(200, verification("approved", "null"), Map.of());
        assertThat(provider.check(MOBILE, REFERENCE, "014567")).isEqualTo(OtpDeliveryProvider.Check.APPROVED);

        var requests = ArgumentCaptor.forClass(HttpRequest.class);
        verify(http, times(2)).sendAsync(requests.capture(), any());
        var send = requests.getAllValues().get(0);
        var check = requests.getAllValues().get(1);
        assertThat(send.uri().toString()).isEqualTo("https://verify.twilio.com/v2/Services/" + SERVICE + "/Verifications");
        assertThat(check.uri().toString()).endsWith("/" + SERVICE + "/VerificationCheck");
        assertThat(send.method()).isEqualTo("POST");
        assertThat(check.method()).isEqualTo("POST");
        assertThat(send.headers().firstValue("Authorization")).contains("Basic " + Base64.getEncoder()
                .encodeToString((KEY + ":fixture-only").getBytes(StandardCharsets.US_ASCII)));
        assertThat(check.headers().firstValue("Content-Type")).contains("application/x-www-form-urlencoded");
        assertThat(body(send)).isEqualTo("To=%2B919100000001&Channel=sms");
        assertThat(body(check)).isEqualTo("VerificationSid=" + REFERENCE + "&Code=014567");
    }

    @Test
    void distinguishesPendingExpiryAndProviderAttemptExhaustion() {
        respond(201, verification("pending", "[{},{}]"), Map.of());
        assertThat(provider.start(MOBILE).firstSend()).isFalse();
        respond(200, verification("pending", "null"), Map.of());
        assertThat(provider.check(MOBILE, REFERENCE, "014567")).isEqualTo(OtpDeliveryProvider.Check.INCORRECT);
        respond(404, "{\"code\":20404}", Map.of());
        assertThat(provider.check(MOBILE, REFERENCE, "014567")).isEqualTo(OtpDeliveryProvider.Check.EXPIRED);
        respond(429, "{\"code\":60202}", Map.of());
        assertThat(provider.check(MOBILE, REFERENCE, "014567")).isEqualTo(OtpDeliveryProvider.Check.ATTEMPTS_EXHAUSTED);
    }

    @Test
    void rejectsOtherRecipientsAndUnexpectedApprovalResponses() {
        assertThat(provider.canSendTo("9100000002")).isFalse();
        assertThatThrownBy(() -> provider.start("9100000002")).isInstanceOf(OtpProviderUnavailableException.class);
        verifyNoInteractions(http);
        respond(200, verification("approved", "null").replace(RECIPIENT, "+919100000002"), Map.of());
        assertThatThrownBy(() -> provider.check(MOBILE, REFERENCE, "014567"))
                .isInstanceOf(OtpProviderUnavailableException.class).hasNoCause();
        respond(200, verification("approved", "null").replace(REFERENCE, "VE" + "e".repeat(32)), Map.of());
        assertThatThrownBy(() -> provider.check(MOBILE, REFERENCE, "014567"))
                .isInstanceOf(OtpProviderUnavailableException.class);
    }

    @Test
    void mapsRateLimitAndRedactsUnauthorizedAndFailedProviderResponses() {
        respond(429, "{\"code\":20429}", Map.of("Retry-After", List.of("47")));
        assertThatThrownBy(() -> provider.start(MOBILE)).isInstanceOfSatisfying(RateLimitExceededException.class,
                error -> assertThat(error.getRetryAfterSeconds()).isEqualTo(47));
        for (int status : new int[]{302, 401, 403, 503}) {
            respond(status, "{\"message\":\"sensitive provider response\"}", Map.of());
            assertThatThrownBy(() -> provider.start(MOBILE))
                    .isInstanceOf(OtpProviderUnavailableException.class)
                    .hasNoCause().hasMessageNotContaining("sensitive");
        }
        respond(200, "sensitive non-JSON response", Map.of());
        assertThatThrownBy(() -> provider.check(MOBILE, REFERENCE, "014567"))
                .isInstanceOf(OtpProviderUnavailableException.class).hasNoCause().hasMessageNotContaining("sensitive");
    }

    @Test
    void failsClosedOnNetworkErrorAndCancelsRequestsPastTheirDeadline() {
        when(http.<String>sendAsync(any(), any()))
                .thenReturn(CompletableFuture.failedFuture(new IOException("private request information")));
        assertThatThrownBy(() -> provider.start(MOBILE))
                .isInstanceOf(OtpProviderUnavailableException.class).hasNoCause();
        var pending = new CompletableFuture<HttpResponse<String>>();
        when(http.<String>sendAsync(any(), any())).thenReturn(pending);
        assertThatThrownBy(() -> provider.check(MOBILE, REFERENCE, "014567"))
                .isInstanceOf(OtpProviderUnavailableException.class).hasNoCause();
        assertThat(pending.isCancelled()).isTrue();
    }

    @SuppressWarnings("unchecked")
    private void respond(int status, String body, Map<String, List<String>> headers) {
        HttpResponse<String> response = mock(HttpResponse.class);
        when(response.statusCode()).thenReturn(status);
        when(response.body()).thenReturn(body);
        when(response.headers()).thenReturn(HttpHeaders.of(headers, (name, value) -> true));
        when(http.<String>sendAsync(any(), any())).thenReturn(CompletableFuture.completedFuture(response));
    }

    private String verification(String status, String attempts) {
        return """
                {"sid":"%s","service_sid":"%s","account_sid":"%s","to":"%s","channel":"sms",
                "status":"%s","send_code_attempts":%s}
                """.formatted(REFERENCE, SERVICE, ACCOUNT, RECIPIENT, status, attempts);
    }

    private String body(HttpRequest request) throws Exception {
        var result = new CompletableFuture<String>();
        var text = new StringBuilder();
        request.bodyPublisher().orElseThrow().subscribe(new Flow.Subscriber<ByteBuffer>() {
            public void onSubscribe(Flow.Subscription subscription) { subscription.request(Long.MAX_VALUE); }
            public void onNext(ByteBuffer bytes) { text.append(StandardCharsets.UTF_8.decode(bytes)); }
            public void onError(Throwable error) { result.completeExceptionally(error); }
            public void onComplete() { result.complete(text.toString()); }
        });
        return result.get(1, TimeUnit.SECONDS);
    }
}
