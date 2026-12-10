package com.etfloans.backend.config;

import com.etfloans.backend.service.FirebasePushDelivery;
import com.google.auth.oauth2.ServiceAccountCredentials;
import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;
import com.google.firebase.messaging.FirebaseMessaging;
import jakarta.annotation.PreDestroy;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import org.springframework.core.env.Environment;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** Optional local QA integration with an explicit service account and no ADC fallback. */
@Configuration(proxyBeanMethods = false)
@Profile("local & !prod & !production")
class FirebaseMessagingConfiguration {
    private static final Logger log = LoggerFactory.getLogger(FirebaseMessagingConfiguration.class);
    private static final String PROJECT = "etf-loans-qa";
    private static final URI TOKEN_SERVER = URI.create("https://oauth2.googleapis.com/token");
    private FirebaseApp app;

    @Bean
    FirebasePushDelivery firebasePushDelivery(Environment environment) {
        if (!"true".equals(environment.getProperty("ETF_FIREBASE_ENABLED"))) {
            return new FirebasePushDelivery(null);
        }
        String json = environment.getProperty("ETF_FIREBASE_SERVICE_ACCOUNT_JSON");
        if (json != null && !json.isBlank()) {
            byte[] bytes = json.getBytes(StandardCharsets.UTF_8);
            try {
                var credentials = ServiceAccountCredentials.fromStream(new ByteArrayInputStream(bytes));
                if (PROJECT.equals(credentials.getProjectId()) && TOKEN_SERVER.equals(credentials.getTokenServerUri())) {
                    app = FirebaseApp.initializeApp(FirebaseOptions.builder()
                            .setCredentials(credentials)
                            .setProjectId(PROJECT)
                            .setConnectTimeout(3_000)
                            .setReadTimeout(5_000)
                            .setWriteTimeout(5_000)
                            .build(), "etf-qa-messaging");
                    return new FirebasePushDelivery(FirebaseMessaging.getInstance(app));
                }
            } catch (IOException | RuntimeException exception) {
                close();
            } finally {
                Arrays.fill(bytes, (byte) 0);
            }
        }
        log.warn("Firebase messaging is disabled because QA credentials could not be initialized");
        return new FirebasePushDelivery(null);
    }

    @PreDestroy
    void close() {
        if (app != null) {
            app.delete();
            app = null;
        }
    }
}
