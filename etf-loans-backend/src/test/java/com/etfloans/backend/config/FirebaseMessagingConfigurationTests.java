package com.etfloans.backend.config;

import com.etfloans.backend.service.FirebasePushDelivery;
import com.google.firebase.FirebaseApp;
import com.google.firebase.IncomingHttpResponse;
import com.google.firebase.messaging.FirebaseMessaging;
import com.google.firebase.messaging.FirebaseMessagingException;
import com.google.firebase.messaging.Message;
import com.google.firebase.messaging.MessagingErrorCode;
import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.mock.env.MockEnvironment;

import java.security.KeyPairGenerator;
import java.util.Base64;
import java.util.List;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class FirebaseMessagingConfigurationTests {
    @Test
    void disabledByDefault() {
        try (var configuration = new LocalConfiguration()) {
            assertThat(configuration.firebasePushDelivery(new MockEnvironment()).sendInboxAlert("test").result())
                    .isEqualTo(FirebasePushDelivery.Result.DISABLED);
        }
    }

    @Test
    void missingOrMalformedCredentialsDisableMessaging() {
        var environment = new MockEnvironment().withProperty("ETF_FIREBASE_ENABLED", "true");
        try (var configuration = new LocalConfiguration()) {
            assertThat(configuration.firebasePushDelivery(environment).sendInboxAlert("test").result())
                    .isEqualTo(FirebasePushDelivery.Result.DISABLED);
            environment.setProperty("ETF_FIREBASE_SERVICE_ACCOUNT_JSON", "{");
            assertThat(configuration.firebasePushDelivery(environment).sendInboxAlert("test").result())
                    .isEqualTo(FirebasePushDelivery.Result.DISABLED);
        }
    }

    @Test
    void productionProfileDisablesLocalIntegrationEvenWithLocalActive() {
        new ApplicationContextRunner()
                .withUserConfiguration(FirebaseMessagingConfiguration.class)
                .withPropertyValues("spring.profiles.active=local,production", "ETF_FIREBASE_ENABLED=true")
                .run(context -> assertThat(context).doesNotHaveBean(FirebasePushDelivery.class));
    }

    @Test
    void initializesOnlyTheQaProjectAndDeletesTheNamedAppOnClose() throws Exception {
        var generator = KeyPairGenerator.getInstance("RSA");
        generator.initialize(2048);
        var privateKey = Base64.getEncoder().encodeToString(generator.generateKeyPair().getPrivate().getEncoded());
        var json = """
                {"type":"service_account","project_id":"%s","client_email":"fake@example.test",
                 "client_id":"123","private_key_id":"test",
                 "private_key":"-----BEGIN PRIVATE KEY-----\\n%s\\n-----END PRIVATE KEY-----\\n",
                 "token_uri":"https://oauth2.googleapis.com/token"}
                """;
        var environment = new MockEnvironment().withProperty("ETF_FIREBASE_ENABLED", "true");
        try (var configuration = new LocalConfiguration()) {
            environment.setProperty("ETF_FIREBASE_SERVICE_ACCOUNT_JSON", json.formatted("wrong-project", privateKey));
            assertThat(configuration.firebasePushDelivery(environment).sendInboxAlert("test").result())
                    .isEqualTo(FirebasePushDelivery.Result.DISABLED);
            assertThat(FirebaseApp.getApps()).isEmpty();
            environment.setProperty("ETF_FIREBASE_SERVICE_ACCOUNT_JSON", json.formatted("etf-loans-qa", privateKey));
            configuration.firebasePushDelivery(environment);
            assertThat(FirebaseApp.getInstance("etf-qa-messaging").getOptions().getProjectId())
                    .isEqualTo("etf-loans-qa");
        }
        assertThat(FirebaseApp.getApps()).isEmpty();
    }

    @Test
    void acceptedNotificationMakesOneProviderCall() throws Exception {
        var messaging = mock(FirebaseMessaging.class);
        assertThat(new FirebasePushDelivery(messaging).sendInboxAlert("test-token").result())
                .isEqualTo(FirebasePushDelivery.Result.ACCEPTED);
        verify(messaging).send(any(Message.class));
    }

    @Test
    void onlyDefinitivelyUnregisteredTokensAreInvalidated() throws Exception {
        var messaging = mock(FirebaseMessaging.class);
        var failure = mock(FirebaseMessagingException.class);
        when(failure.getMessagingErrorCode()).thenReturn(MessagingErrorCode.UNREGISTERED, MessagingErrorCode.INVALID_ARGUMENT);
        when(messaging.send(any(Message.class))).thenThrow(failure, failure, new IllegalStateException("test"));
        var delivery = new FirebasePushDelivery(messaging);
        assertThat(delivery.sendInboxAlert("test-token").result()).isEqualTo(FirebasePushDelivery.Result.UNREGISTERED);
        assertThat(delivery.sendInboxAlert("test-token").result()).isEqualTo(FirebasePushDelivery.Result.FAILED);
        assertThat(delivery.sendInboxAlert("test-token").result()).isEqualTo(FirebasePushDelivery.Result.FAILED);
    }

    @Test
    void observesRetryAfterOnlyForExplicitProviderRejections() throws Exception {
        var messaging = mock(FirebaseMessaging.class);
        var failure = mock(FirebaseMessagingException.class);
        var response = mock(IncomingHttpResponse.class);
        when(failure.getHttpResponse()).thenReturn(response, (IncomingHttpResponse) null);
        when(response.getStatusCode()).thenReturn(429);
        when(response.getHeaders()).thenReturn(Map.of("retry-after", List.of("120")));
        when(messaging.send(any(Message.class))).thenThrow(failure);
        var delivery = new FirebasePushDelivery(messaging);
        assertThat(delivery.sendInboxAlert("test-token"))
                .isEqualTo(new FirebasePushDelivery.Attempt(FirebasePushDelivery.Result.RETRYABLE, 120));
        assertThat(delivery.sendInboxAlert("test-token").result()).isEqualTo(FirebasePushDelivery.Result.FAILED);
    }

    private static final class LocalConfiguration extends FirebaseMessagingConfiguration implements AutoCloseable {
        @Override
        public void close() {
            super.close();
        }
    }
}
