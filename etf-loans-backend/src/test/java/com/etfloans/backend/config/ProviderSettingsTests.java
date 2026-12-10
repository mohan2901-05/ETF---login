package com.etfloans.backend.config;

import com.etfloans.backend.service.MockOtpDeliveryProvider;
import com.etfloans.backend.service.OtpDeliveryProvider;
import com.etfloans.backend.service.TwilioVerifyOtpProvider;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.core.env.SystemEnvironmentPropertySource;
import org.springframework.mock.env.MockEnvironment;

import java.time.Duration;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class ProviderSettingsTests {
    private static final String SANDBOX = "etf.providers.provider-sandbox.";

    @Test
    void defaultsAndExplicitModesFollowEnvironmentIsolation() {
        assertThat(ProviderSettings.load(environment("local")).mode()).isEqualTo(ProviderSettings.Mode.SYNTHETIC);
        assertThat(ProviderSettings.load(environment("qa")).mode()).isEqualTo(ProviderSettings.Mode.SANDBOX);
        assertThat(ProviderSettings.load(environment("prod")).mode()).isEqualTo(ProviderSettings.Mode.PRODUCTION);
        for (String profile : new String[]{"qa", "prod", "production", "test"}) {
            String mode = profile.equals("qa") ? "synthetic" : "provider-sandbox";
            assertThatThrownBy(() -> ProviderSettings.load(environment(profile).withProperty("etf.providers.mode", mode)))
                    .hasMessage("etf.providers.mode is incompatible with the active Spring profile");
        }
        assertThatThrownBy(() -> ProviderSettings.load(environment("qa")
                .withProperty("etf.providers.production.firebase.enabled", "true")))
                .hasMessage("etf.providers.production.firebase.enabled requires the matching provider mode");
    }

    @Test
    void localSandboxKeepsSyntheticOtpWhenOnlyAnUnrelatedProductIsEnabled() {
        var sandbox = new ApplicationContextRunner()
                .withUserConfiguration(AuthenticationEnvironment.class, MockOtpDeliveryProvider.class)
                .withPropertyValues("spring.profiles.active=local", "etf.providers.mode=provider-sandbox",
                        "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_loans_device",
                        "server.address=127.0.0.1", "spring.flyway.enabled=false", "spring.jpa.hibernate.ddl-auto=validate",
                        "etf.otp.development-key=an-isolated-development-key-for-tests");
        sandbox.withPropertyValues(SANDBOX + "firebase.enabled=true", SANDBOX + "firebase.project-id=etf-local-demo",
                        "etf.otp.mock-enabled=true", "etf.eligibility.synthetic-enabled=true")
                .run(context -> assertThat(context).hasSingleBean(MockOtpDeliveryProvider.class));
    }

    @Test
    void readsProductEnvironmentVariablesAndValidatesIndependentTimeouts() {
        var environment = environment("qa");
        environment.getPropertySources().addFirst(new SystemEnvironmentPropertySource("provider environment", Map.of(
                "ETF_PROVIDERS_PROVIDER_SANDBOX_FIREBASE_ENABLED", "true",
                "ETF_PROVIDERS_PROVIDER_SANDBOX_FIREBASE_PROJECT_ID", "etf-local-demo",
                "ETF_PROVIDERS_PROVIDER_SANDBOX_FIREBASE_CONNECT_TIMEOUT_MS", "500")));
        assertThat(ProviderSettings.load(environment).enabledProducts()).containsExactlyEntriesOf(Map.of(
                ProviderSettings.Product.FIREBASE, new ProviderSettings.Timeouts(Duration.ofMillis(500), Duration.ofSeconds(10))));
        environment.setProperty(SANDBOX + "firebase.request-timeout-ms", "499");
        assertThatThrownBy(() -> ProviderSettings.load(environment)).hasMessageContaining("must be at least the connect timeout");
        environment.setProperty(SANDBOX + "firebase.request-timeout-ms", "30001");
        assertThatThrownBy(() -> ProviderSettings.load(environment)).hasMessageContaining("between 100 and 30000");
    }

    @Test
    void requiresTrialRecipientAndKeepsInvalidValuesAndCausesOutOfDiagnostics() {
        String twilio = SANDBOX + "twilio.";
        var environment = environment("qa").withProperty(twilio + "enabled", "true")
                .withProperty(twilio + "account-sid", "AC" + "0".repeat(32))
                .withProperty(twilio + "api-key-sid", "SK" + "0".repeat(32))
                .withProperty(twilio + "api-key-secret", "${sensitive-test-marker}");
        assertThatThrownBy(() -> ProviderSettings.load(environment))
                .hasMessage(twilio + "api-key-secret could not be resolved").hasNoCause();
        environment.setProperty(twilio + "api-key-secret", "test-only-placeholder");
        assertThatThrownBy(() -> ProviderSettings.load(environment)).hasMessageContaining(twilio + "verify-service-sid");
        environment.setProperty(twilio + "verify-service-sid", "VA" + "0".repeat(32));
        assertThatThrownBy(() -> ProviderSettings.load(environment)).hasMessageContaining(twilio + "trial-recipient");
        environment.setProperty(twilio + "trial-recipient", "+919100000000");
        assertThat(ProviderSettings.load(environment).enabledProducts()).containsKey(ProviderSettings.Product.TWILIO);
    }

    @Test
    void loadsExactlyOneTwilioAdapterInLocalSandboxAndProduction() {
        var runner = new ApplicationContextRunner().withBean(ObjectMapper.class, ObjectMapper::new)
                .withUserConfiguration(AuthenticationEnvironment.class, TwilioVerifyConfiguration.class,
                        MockOtpDeliveryProvider.class)
                .withPropertyValues("spring.flyway.enabled=false", "spring.jpa.hibernate.ddl-auto=validate");
        var local = runner.withPropertyValues("spring.profiles.active=local", "etf.providers.mode=provider-sandbox",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_borrower_dev",
                "spring.datasource.username=borrower_dev_runtime", "server.address=127.0.0.1",
                "etf.otp.development-key=an-isolated-development-key-for-tests");
        local.withPropertyValues(twilioProperties(SANDBOX)).withPropertyValues(
                SANDBOX + "twilio.trial-recipient=+919100000000",
                "etf.pan.synthetic-enabled=true", "etf.eligibility.synthetic-enabled=true",
                "etf.loan-acceptance.synthetic-enabled=true", "etf.loan-servicing.synthetic-enabled=true",
                "etf.payments.synthetic-enabled=true").run(context ->
                assertThat(context).hasSingleBean(OtpDeliveryProvider.class).hasSingleBean(TwilioVerifyOtpProvider.class)
                        .doesNotHaveBean(MockOtpDeliveryProvider.class));
        local.withPropertyValues(twilioProperties(SANDBOX)).withPropertyValues(
                SANDBOX + "twilio.trial-recipient=+919100000000", "etf.otp.mock-enabled=true")
                .run(context -> assertThat(context.getStartupFailure())
                        .hasMessage("Live OTP requires mock OTP and demo access to be disabled"));
        local.withPropertyValues(twilioProperties(SANDBOX)).withPropertyValues(
                SANDBOX + "twilio.trial-recipient=+919100000000",
                "spring.datasource.username=unapproved_role").run(context ->
                assertThat(context.getStartupFailure()).hasMessageContaining("authorized isolated database"));

        runner.withPropertyValues("spring.profiles.active=production",
                        "spring.datasource.url=jdbc:postgresql://host.example/borrower",
                        "spring.datasource.username=runtime", "spring.datasource.password=fixture-only",
                        "app.cors.allowed-origins=https://example.com", "server.ssl.enabled=true",
                        "server.forward-headers-strategy=none")
                .withPropertyValues(twilioProperties("etf.providers.production.")).run(context ->
                        assertThat(context).hasSingleBean(OtpDeliveryProvider.class).hasSingleBean(TwilioVerifyOtpProvider.class)
                                .doesNotHaveBean(MockOtpDeliveryProvider.class));
    }

    private String[] twilioProperties(String prefix) {
        String twilio = prefix + "twilio.";
        return new String[]{twilio + "enabled=true", twilio + "account-sid=AC" + "0".repeat(32),
                twilio + "api-key-sid=SK" + "0".repeat(32), twilio + "api-key-secret=fixture-only",
                twilio + "verify-service-sid=VA" + "0".repeat(32)};
    }

    @Test
    void loadsCashfreeProductsIndependentlyFromLauncherVariables() {
        var secureId = Map.<String, Object>of(
                "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_SECURE_ID_ENABLED", "true",
                "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_SECURE_ID_CLIENT_ID", "fixture-secure-id",
                "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_SECURE_ID_CLIENT_SECRET", "fixture-secure-secret");
        var payouts = Map.<String, Object>of(
                "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_PAYOUTS_ENABLED", "true",
                "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_PAYOUTS_CLIENT_ID", "fixture-payout-id",
                "ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_PAYOUTS_CLIENT_SECRET", "fixture-payout-secret");
        var environment = environment("local");
        environment.getPropertySources().addFirst(new SystemEnvironmentPropertySource(
                "launcher mode", Map.of("ETF_PROVIDERS_MODE", "provider-sandbox")));
        environment.getPropertySources().addFirst(new SystemEnvironmentPropertySource("secure ID", secureId));
        assertThat(ProviderSettings.load(environment).enabledProducts())
                .containsOnlyKeys(ProviderSettings.Product.CASHFREE_SECURE_ID);

        environment.getPropertySources().addFirst(new SystemEnvironmentPropertySource("payouts", payouts));
        assertThat(ProviderSettings.load(environment).enabledProducts())
                .containsOnlyKeys(ProviderSettings.Product.CASHFREE_SECURE_ID, ProviderSettings.Product.CASHFREE_PAYOUTS);

        environment.getPropertySources().remove("secure ID");
        assertThat(ProviderSettings.load(environment).enabledProducts())
                .containsOnlyKeys(ProviderSettings.Product.CASHFREE_PAYOUTS);
    }

    @Test
    void requiresSeparateCredentialsForEachCashfreeProduct() {
        var environment = environment("qa");
        for (String product : new String[]{"cashfree-secure-id", "cashfree-payments", "cashfree-payouts"}) {
            String key = SANDBOX + product + ".";
            environment.setProperty(key + "enabled", "true");
            environment.setProperty(key + "client-id", "test-" + product);
            environment.setProperty(key + "client-secret", "test-" + product);
        }
        assertThat(ProviderSettings.load(environment).enabledProducts()).hasSize(3);
        environment.setProperty(SANDBOX + "cashfree-payouts.client-secret", "test-cashfree-payments");
        assertThatThrownBy(() -> ProviderSettings.load(environment))
                .hasMessage(SANDBOX + "cashfree-payouts.client-secret must be distinct for each Cashfree product");
    }

    private MockEnvironment environment(String profile) {
        var environment = new MockEnvironment();
        environment.setActiveProfiles(profile);
        return environment;
    }
}
