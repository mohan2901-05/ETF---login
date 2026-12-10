package com.etfloans.backend.config;

import com.etfloans.backend.service.FirebasePushDelivery;
import com.etfloans.backend.service.PushDeliveryWorker;
import com.etfloans.backend.service.PushDeviceService;
import com.etfloans.backend.service.PushTokenCipher;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.EnableScheduling;

@Configuration
@Profile("local & !prod & !production")
@ConditionalOnProperty(name = "etf.push.enabled", havingValue = "true")
@EnableScheduling
class PushNotificationConfiguration {
    private final PushTokenCipher cipher;
    private final int reminderDays;

    PushNotificationConfiguration(Environment environment) {
        PushTokenCipher configured = null;
        if (AuthenticationEnvironment.isPushFixture(environment)) {
            try {
                configured = new PushTokenCipher(
                        environment.getRequiredProperty("ETF_FIREBASE_PUSH_ENCRYPTION_KEY"),
                        environment.getRequiredProperty("ETF_FIREBASE_PUSH_FINGERPRINT_KEY"));
            } catch (IllegalArgumentException | IllegalStateException failure) {
                // Startup and financial features remain available if the optional keys cannot be loaded.
            }
        }
        if (configured == null) {
            LoggerFactory.getLogger(getClass()).warn("Push registration and delivery require the local V11 fixture and keys");
        }
        cipher = configured;
        int days = -1;
        try {
            days = Integer.parseInt(environment.getProperty("ETF_PUSH_REMINDER_DAYS", "-1"));
        } catch (NumberFormatException ignored) {
            LoggerFactory.getLogger(getClass()).warn("EMI reminder timing is invalid");
        }
        reminderDays = days;
    }

    @Bean
    PushDeviceService pushDeviceService(JdbcTemplate jdbc) {
        return new PushDeviceService(jdbc, cipher);
    }

    @Bean
    PushDeliveryWorker pushDeliveryWorker(JdbcTemplate jdbc, FirebasePushDelivery delivery) {
        return new PushDeliveryWorker(jdbc, cipher, delivery, reminderDays);
    }
}
