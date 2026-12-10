package com.etfloans.backend;

import com.etfloans.backend.model.OtpChallenges;
import com.etfloans.backend.repository.OtpChallengesRepository;
import com.etfloans.backend.service.OtpDeliveryProvider;
import com.etfloans.backend.service.OtpProviderUnavailableException;
import com.etfloans.backend.service.RateLimitExceededException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

import java.time.LocalDateTime;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static com.etfloans.backend.service.OtpDeliveryProvider.Check.*;
import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest(properties = {
        "etf.otp.mock-enabled=false", "etf.demo.enabled=false",
        "spring.datasource.url=jdbc:h2:mem:otp_provider_suite;DB_CLOSE_DELAY=-1;MODE=PostgreSQL",
        "spring.datasource.driver-class-name=org.h2.Driver", "spring.datasource.username=sa", "spring.datasource.password=",
        "spring.flyway.enabled=false", "spring.jpa.hibernate.ddl-auto=create-drop",
        "spring.jpa.properties.hibernate.dialect=org.hibernate.dialect.H2Dialect"
})
@AutoConfigureMockMvc
@ActiveProfiles("test")
class ProviderOtpFlowTests {
    private static final String CODE = "014567";
    private static final String PASSWORD = "fixture-only-password";
    @Autowired private MockMvc mvc;
    @Autowired private ObjectMapper mapper;
    @Autowired private OtpChallengesRepository challenges;
    @Autowired private JdbcTemplate jdbc;
    @MockitoBean private OtpDeliveryProvider provider;

    @BeforeEach
    void configureProvider() {
        when(provider.name()).thenReturn("twilio-verify");
        when(provider.canSendTo(anyString())).thenReturn(true);
    }

    @Test
    void concurrentApprovedChecksIssueOneSessionAndRejectReplay() throws Exception {
        String mobile = "9100000101";
        String reference = newVerification(mobile);
        String challenge = send(mobile);
        var checking = new CountDownLatch(1);
        var release = new CountDownLatch(1);
        when(provider.check(mobile, reference, CODE)).thenAnswer(invocation -> {
            checking.countDown();
            assertThat(release.await(5, TimeUnit.SECONDS)).isTrue();
            return APPROVED;
        });
        var executor = Executors.newFixedThreadPool(2);
        try {
            var first = executor.submit(() -> verifyOtp("/otp/verify", mobile, challenge)
                    .andExpect(status().isOk()).andExpect(jsonPath("$.accessToken").isNotEmpty()));
            assertThat(checking.await(5, TimeUnit.SECONDS)).isTrue();
            var second = executor.submit(() -> verifyOtp("/otp/verify", mobile, challenge)
                    .andExpect(status().isBadRequest()).andExpect(jsonPath("$.accessToken").doesNotExist()));
            release.countDown();
            first.get(5, TimeUnit.SECONDS);
            second.get(5, TimeUnit.SECONDS);
        } finally {
            release.countDown();
            executor.shutdownNow();
        }
        verifyOtp("/otp/verify", mobile, challenge).andExpect(status().isBadRequest());
        verify(provider, times(1)).check(mobile, reference, CODE);
        assertThat(get(challenge).getOtpHash()).isEqualTo(reference);
        assertThat(get(challenge).getConsumedAt()).isNotNull();
    }

    @Test
    void wrongCodesPersistAttemptsAndResendKeepsTheSameProviderBudget() throws Exception {
        String mobile = "9100000102";
        String reference = newVerification(mobile);
        String first = send(mobile);
        when(provider.check(mobile, reference, CODE)).thenReturn(INCORRECT);
        verifyOtp("/otp/verify", mobile, first).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.message").value("Invalid OTP."));
        assertThat(get(first).getAttemptCount()).isEqualTo(1);
        var originalExpiry = get(first).getExpiresAt();
        jdbc.update("update otp_challenges set created_at = ? where challenge_id = ?",
                LocalDateTime.now().minusMinutes(1), UUID.fromString(first));
        when(provider.start(mobile)).thenReturn(new OtpDeliveryProvider.Verification(reference, false));
        var next = challenge("/otp/resend", Map.of("mobileNumber", mobile, "challengeId", first));
        assertThat(next).isNotEqualTo(first);
        assertThat(get(next).getExpiresAt()).isEqualTo(originalExpiry);
        assertThat(get(next).getAttemptCount()).isEqualTo(1);
        verifyOtp("/otp/verify", mobile, first).andExpect(status().isBadRequest());
        for (int attempt = 0; attempt < 4; attempt++) {
            verifyOtp("/otp/verify", mobile, next).andExpect(status().isBadRequest());
        }
        verifyOtp("/otp/verify", mobile, next).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.message").value("Maximum verification attempts exceeded. Try again later."));
        verify(provider, times(5)).check(mobile, reference, CODE);
    }

    @Test
    void recordsProviderExpiryAndRejectsLaterChecksLocally() throws Exception {
        String mobile = "9100000103";
        String reference = newVerification(mobile);
        String challenge = send(mobile);
        when(provider.check(mobile, reference, CODE)).thenReturn(EXPIRED);
        verifyOtp("/otp/verify", mobile, challenge).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.message").value("OTP has expired. Request a new one."));
        assertThat(get(challenge).getExpiresAt()).isBeforeOrEqualTo(LocalDateTime.now());
        verifyOtp("/otp/verify", mobile, challenge).andExpect(status().isBadRequest());
        verify(provider, times(1)).check(mobile, reference, CODE);
    }

    @Test
    void neverBindsARepeatedSidToAnotherPurposeOrAdoptsAnUnknownRepeat() throws Exception {
        String mobile = "9100000104";
        String reference = newVerification(mobile);
        String legacy = send(mobile);
        when(provider.start(mobile)).thenReturn(new OtpDeliveryProvider.Verification(reference, false));
        String registration = challenge("/password/registration/start", Map.of("mobileNumber", mobile));
        verifyOtp("/password/registration/verify", mobile, registration).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.grantToken").doesNotExist());
        verify(provider, never()).check(anyString(), anyString(), anyString());
        when(provider.check(mobile, reference, CODE)).thenReturn(APPROVED);
        verifyOtp("/otp/verify", mobile, legacy).andExpect(status().isOk());

        String other = "9100000105";
        when(provider.start(other)).thenReturn(new OtpDeliveryProvider.Verification(reference, false));
        verifyOtp("/otp/verify", other, send(other)).andExpect(status().isBadRequest());
        verify(provider, never()).check(eq(other), anyString(), anyString());
    }

    @Test
    void passwordLoginSurfacesRateLimitsAndProviderFailureWithoutIssuingASession() throws Exception {
        String mobile = "9100000106";
        String reference = newVerification(mobile);
        String registration = challenge("/password/registration/start", Map.of("mobileNumber", mobile));
        when(provider.check(mobile, reference, CODE)).thenReturn(APPROVED);
        String grant = response(verifyOtp("/password/registration/verify", mobile, registration)
                .andExpect(status().isOk()).andExpect(jsonPath("$.accessToken").doesNotExist())).path("grantToken").asText();
        request("/password/registration/complete", Map.of("grantToken", grant, "password", PASSWORD))
                .andExpect(status().isNoContent());

        when(provider.start(mobile)).thenThrow(new RateLimitExceededException(45));
        var login = Map.of("mobileNumber", mobile, "password", PASSWORD);
        request("/password/login/start", login).andExpect(status().isTooManyRequests())
                .andExpect(header().string("Retry-After", "45")).andExpect(jsonPath("$.challengeId").doesNotExist());
        String loginReference = newVerification(mobile);
        String challenge = challenge("/password/login/start", login);
        when(provider.check(mobile, loginReference, CODE)).thenThrow(new OtpProviderUnavailableException())
                .thenReturn(APPROVED);
        verifyOtp("/password/login/verify", mobile, challenge).andExpect(status().isServiceUnavailable())
                .andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.accessToken").doesNotExist());
        assertThat(get(challenge).getConsumedAt()).isNull();
        verifyOtp("/password/login/verify", mobile, challenge).andExpect(status().isOk())
                .andExpect(jsonPath("$.user.newUser").value(false));
    }

    @Test
    void existingPasswordAccountUsesRecoveryInsteadOfRegistration() throws Exception {
        String mobile = "9100000109";
        String reference = newVerification(mobile);
        String registration = challenge("/password/registration/start", Map.of("mobileNumber", mobile));
        when(provider.check(mobile, reference, CODE)).thenReturn(APPROVED);
        String grant = response(verifyOtp("/password/registration/verify", mobile, registration)
                .andExpect(status().isOk())).path("grantToken").asText();
        request("/password/registration/complete", Map.of("grantToken", grant, "password", PASSWORD))
                .andExpect(status().isNoContent());
        var userId = jdbc.queryForObject("select id from users where mobile_number = ?", UUID.class, mobile);

        clearInvocations(provider);
        String existing = challenge("/password/registration/start", Map.of("mobileNumber", mobile));
        verifyOtp("/password/registration/verify", mobile, existing).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.grantToken").doesNotExist());
        verifyNoInteractions(provider);

        String recoveryReference = newVerification(mobile);
        String recovery = challenge("/password/recovery/start", Map.of("mobileNumber", mobile));
        when(provider.check(mobile, recoveryReference, CODE)).thenReturn(APPROVED);
        String recoveryGrant = response(verifyOtp("/password/recovery/verify", mobile, recovery)
                .andExpect(status().isOk()).andExpect(jsonPath("$.accessToken").doesNotExist())).path("grantToken").asText();
        request("/password/recovery/complete", Map.of("grantToken", recoveryGrant, "password", "new-fixture-password"))
                .andExpect(status().isNoContent());
        assertThat(jdbc.queryForObject("select id from users where mobile_number = ?", UUID.class, mobile)).isEqualTo(userId);
    }

    @Test
    void validPasswordLoginSurfacesBlockedTrialRecipient() throws Exception {
        String mobile = "9100000110";
        String reference = newVerification(mobile);
        String registration = challenge("/password/registration/start", Map.of("mobileNumber", mobile));
        when(provider.check(mobile, reference, CODE)).thenReturn(APPROVED);
        String grant = response(verifyOtp("/password/registration/verify", mobile, registration)
                .andExpect(status().isOk())).path("grantToken").asText();
        request("/password/registration/complete", Map.of("grantToken", grant, "password", PASSWORD))
                .andExpect(status().isNoContent());

        clearInvocations(provider);
        when(provider.canSendTo(mobile)).thenReturn(false);
        request("/password/login/start", Map.of("mobileNumber", mobile, "password", PASSWORD))
                .andExpect(status().isServiceUnavailable()).andExpect(jsonPath("$.challengeId").doesNotExist());
        verify(provider, never()).start(mobile);
    }

    @Test
    void preservesAnonymousSuppressionOnProviderFailureOrBlockedRecipient() throws Exception {
        String mobile = "9100000107";
        when(provider.start(mobile)).thenThrow(new OtpProviderUnavailableException());
        String failed = send(mobile);
        when(provider.canSendTo(mobile)).thenReturn(false);
        String blocked = send(mobile);
        assertThat(get(blocked).getDeliveryProvider()).isEqualTo(get(failed).getDeliveryProvider());
        verifyOtp("/otp/verify", mobile, blocked).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.message").value("Invalid OTP."));
        verify(provider, times(1)).start(mobile);
        verify(provider, never()).check(anyString(), anyString(), anyString());
    }

    @Test
    void refusesSyntheticAndMalformedLegacyChallengeReferencesInLiveMode() throws Exception {
        String mobile = "9100000108";
        for (String previousProvider : new String[]{"mock", "unknown-provider"}) {
            var previous = new OtpChallenges(UUID.randomUUID(), mobile, "unused-hash",
                    LocalDateTime.now().plusMinutes(1), 5, previousProvider);
            challenges.save(previous);
            verifyOtp("/otp/verify", mobile, previous.getChallengeId().toString()).andExpect(status().isBadRequest());
        }
        verify(provider, never()).check(anyString(), anyString(), anyString());
    }

    private String newVerification(String mobile) {
        String reference = "VE" + UUID.randomUUID().toString().replace("-", "");
        doReturn(new OtpDeliveryProvider.Verification(reference, true)).when(provider).start(mobile);
        return reference;
    }

    private String send(String mobile) throws Exception {
        return challenge("/otp/send", Map.of("mobileNumber", mobile));
    }

    private String challenge(String path, Map<String, String> body) throws Exception {
        return response(request(path, body).andExpect(status().isOk())
                .andExpect(jsonPath("$.developmentOtp").doesNotExist())).path("challengeId").asText();
    }

    private OtpChallenges get(String id) {
        return challenges.findById(UUID.fromString(id)).orElseThrow();
    }

    private ResultActions verifyOtp(String path, String mobile, String challenge) throws Exception {
        return request(path, Map.of("mobileNumber", mobile, "challengeId", challenge, "otp", CODE));
    }

    private ResultActions request(String path, Map<String, String> body) throws Exception {
        return mvc.perform(post("/api/auth" + path).contentType(MediaType.APPLICATION_JSON)
                .content(mapper.writeValueAsString(body)));
    }

    private JsonNode response(ResultActions actions) throws Exception {
        return mapper.readTree(actions.andReturn().getResponse().getContentAsString());
    }
}
