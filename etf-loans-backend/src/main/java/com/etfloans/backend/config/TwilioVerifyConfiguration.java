package com.etfloans.backend.config;

import com.etfloans.backend.service.TwilioVerifyOtpProvider;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import org.springframework.core.env.Environment;

@Configuration(proxyBeanMethods = false)
public class TwilioVerifyConfiguration {
    @Bean
    @Profile("local | qa")
    @ConditionalOnProperty(name = "etf.providers.provider-sandbox.twilio.enabled", havingValue = "true")
    TwilioVerifyOtpProvider sandboxTwilioVerify(Environment environment, ProviderSettings settings, ObjectMapper mapper) {
        return twilio(environment, settings, mapper);
    }

    @Bean
    @Profile("prod | production")
    @ConditionalOnProperty(name = "etf.providers.production.twilio.enabled", havingValue = "true")
    TwilioVerifyOtpProvider productionTwilioVerify(Environment environment, ProviderSettings settings, ObjectMapper mapper) {
        return twilio(environment, settings, mapper);
    }

    private TwilioVerifyOtpProvider twilio(Environment environment, ProviderSettings settings, ObjectMapper mapper) {
        String prefix = ProviderSettings.twilioPrefix(settings.mode());
        return new TwilioVerifyOtpProvider(
                environment.getRequiredProperty(prefix + "account-sid"),
                environment.getRequiredProperty(prefix + "api-key-sid"),
                environment.getRequiredProperty(prefix + "api-key-secret"),
                environment.getRequiredProperty(prefix + "verify-service-sid"),
                settings.mode() == ProviderSettings.Mode.SANDBOX
                        ? environment.getRequiredProperty(prefix + "trial-recipient") : null,
                settings.enabledProducts().get(ProviderSettings.Product.TWILIO), mapper);
    }
}
