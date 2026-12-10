package com.etfloans.backend.config;

import com.etfloans.backend.service.MockOtpDeliveryProvider;
import com.etfloans.backend.service.OtpDeliveryProvider;
import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.mock;

class AuthenticationEnvironmentTests {
    private final ApplicationContextRunner runner = new ApplicationContextRunner()
            .withUserConfiguration(AuthenticationEnvironment.class);

    @Test
    void productionRejectsMockOtpAndDemoAtStartup() {
        for (String property : new String[]{"etf.otp.mock-enabled=true", "etf.demo.enabled=true"}) {
            runner.withPropertyValues("spring.profiles.active=production", property)
                    .run(context -> assertThat(context).hasFailed()
                            .getFailure().hasMessage("Mock OTP and demo access require an isolated local or test profile"));
        }
    }

    @Test
    void productionRejectsMixedProfilesAndReservedDatabases() {
        runner.withPropertyValues("spring.profiles.active=prod,local", "etf.otp.mock-enabled=true")
                .run(context -> assertThat(context).hasFailed());
        runner.withPropertyValues("spring.profiles.active=prod", "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_loans_device")
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void productionRejectsEverySyntheticFeature() {
        var production = runner.withPropertyValues("spring.profiles.active=production",
                "spring.datasource.url=jdbc:postgresql://production.invalid/borrower");
        for (String feature : new String[]{"pan", "eligibility", "loan-pricing", "verification",
                "loan-acceptance", "loan-servicing", "payments"}) {
            production.withPropertyValues("etf." + feature + ".synthetic-enabled=true")
                    .run(context -> assertThat(context).hasFailed());
        }
    }

    @Test
    void hostedEnvironmentsRequireAnExplicitProfileAndLiveOtpAdapter() {
        runner.run(context -> assertThat(context).hasFailed());
        for (String profile : new String[]{"qa", "production", "prod"}) {
            var hosted = hosted(profile);
            hosted.withUserConfiguration(MockOtpDeliveryProvider.class)
                    .run(context -> assertThat(context).hasFailed().getFailure()
                            .hasMessage("Hosted configuration requires exactly one live OTP delivery adapter"));
            hosted.withBean(OtpDeliveryProvider.class, () -> mock(OtpDeliveryProvider.class))
                    .run(context -> assertThat(context).hasNotFailed());
            for (String override : new String[]{"spring.profiles.active=" + profile + ",local",
                    "spring.flyway.enabled=true", "spring.datasource.password=",
                    "app.cors.allowed-origins=https://*.example.invalid",
                    "app.cors.allowed-origins=http://app.example.invalid"}) {
                hosted.withPropertyValues(override)
                        .withBean(OtpDeliveryProvider.class, () -> mock(OtpDeliveryProvider.class))
                        .run(context -> assertThat(context).hasFailed());
            }
        }
    }

    @Test
    void productionCannotDisableTlsOrTrustForwardedHeaders() {
        for (String override : new String[]{"server.ssl.enabled=false",
                "server.forward-headers-strategy=framework", "server.forward-headers-strategy=native"}) {
            hosted("production").withPropertyValues(override)
                    .withBean(OtpDeliveryProvider.class, () -> mock(OtpDeliveryProvider.class))
                    .run(context -> assertThat(context).hasFailed().getFailure()
                            .hasMessage("Production requires direct TLS and disabled forwarded-header processing"));
        }
    }

    private ApplicationContextRunner hosted(String profile) {
        return runner.withPropertyValues("spring.profiles.active=" + profile,
                "spring.datasource.url=jdbc:postgresql://db.example.invalid/borrower",
                "spring.datasource.username=fixture_runtime", "spring.datasource.password=fixture-password",
                "spring.flyway.enabled=false", "spring.jpa.hibernate.ddl-auto=validate",
                "app.cors.allowed-origins=https://app.example.invalid",
                "server.ssl.enabled=true", "server.forward-headers-strategy=none");
    }

    @Test
    void quoteRegressionDatabaseIsReservedForIsolatedTests() {
        String url = "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_be04_suite";
        runner.withPropertyValues("spring.profiles.active=test", url, "spring.jpa.hibernate.ddl-auto=validate")
                .run(context -> assertThat(context).hasNotFailed());
        runner.withPropertyValues("spring.profiles.active=production", url)
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void pushFixtureRequiresItsPortRuntimeRoleAndLocalOptIn() {
        var local = runner.withPropertyValues("spring.profiles.active=local",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:55451/etf_cf05a_fixture",
                "spring.datasource.username=fcm02_runtime", "etf.push.enabled=true",
                "server.address=127.0.0.1", "spring.jpa.hibernate.ddl-auto=validate", "spring.flyway.enabled=false",
                "etf.otp.development-key=local-test-fixture-key-for-guard-only");
        local.run(context -> assertThat(context).hasNotFailed());
        for (String override : new String[]{"spring.profiles.active=production",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_cf05a_fixture",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:55450/etf_cf05a_fixture",
                "spring.datasource.username=fcm02_owner", "etf.push.enabled=false", "spring.flyway.enabled=true"}) {
            local.withPropertyValues(override).run(context -> assertThat(context).hasFailed());
        }
    }

    @Test
    void acceptanceRequiresTheDedicatedRuntimeAndExplicitLocalOptIn() {
        String url = "spring.datasource.url=jdbc:postgresql://127.0.0.1:55437/etf_be06";
        var local = runner.withPropertyValues("spring.profiles.active=local", url,
                "spring.datasource.username=be06_runtime", "server.address=127.0.0.1",
                "spring.jpa.hibernate.ddl-auto=validate", "spring.flyway.enabled=false",
                "etf.otp.development-key=local-test-fixture-key-for-guard-only");
        local.run(context -> assertThat(context).hasFailed());
        var acceptance = local.withPropertyValues("etf.loan-acceptance.synthetic-enabled=true");
        acceptance.run(context -> assertThat(context).hasNotFailed());
        acceptance.withPropertyValues("spring.datasource.username=be06_owner")
                .run(context -> assertThat(context).hasFailed());
        acceptance.withPropertyValues("spring.datasource.url=jdbc:postgresql://127.0.0.1:55435/etf_loans_device")
                .run(context -> assertThat(context).hasFailed());
        runner.withPropertyValues("spring.profiles.active=prod", url)
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void servicingRequiresBothFlagsAndExactV8Tuple() {
        var local = runner.withPropertyValues("spring.profiles.active=local",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:55438/etf_be07",
                "spring.datasource.username=be07_runtime", "server.address=127.0.0.1",
                "spring.jpa.hibernate.ddl-auto=validate", "spring.flyway.enabled=false",
                "etf.otp.development-key=local-test-fixture-key-for-guard-only",
                "etf.loan-servicing.synthetic-enabled=true");
        local.run(context -> assertThat(context).hasFailed());
        var servicing = local.withPropertyValues("etf.loan-acceptance.synthetic-enabled=true");
        servicing.run(context -> assertThat(context).hasNotFailed());
        servicing.withPropertyValues("spring.datasource.username=be07_operator")
                .run(context -> assertThat(context).hasFailed());
        servicing.withPropertyValues("spring.datasource.url=jdbc:postgresql://127.0.0.1:55437/etf_be07")
                .run(context -> assertThat(context).hasFailed());
        servicing.withPropertyValues("spring.profiles.active=local,production")
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void paymentsRequireLocalServicingAndTheBorrowerRuntime() {
        String url = "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_borrower_dev";
        var payments = runner.withPropertyValues(url, "spring.profiles.active=local",
                "spring.datasource.username=borrower_dev_runtime", "server.address=127.0.0.1",
                "spring.flyway.enabled=false", "spring.jpa.hibernate.ddl-auto=validate",
                "etf.otp.development-key=local-test-fixture-key-for-guard-only",
                "etf.loan-acceptance.synthetic-enabled=true", "etf.loan-servicing.synthetic-enabled=true",
                "etf.payments.synthetic-enabled=true");
        payments.run(context -> assertThat(context).hasNotFailed());
        payments.withPropertyValues("spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_be08_rehearsal")
                .run(context -> assertThat(context).hasNotFailed());
        var handover = payments.withPropertyValues("spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_qa_handover",
                "spring.datasource.username=etf_qa_handover_runtime", "etf.otp.mock-enabled=true");
        handover.run(context -> assertThat(context).hasNotFailed());
        for (String override : new String[]{"spring.datasource.username=etf_qa_handover_operator",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:55439/etf_qa_handover",
                "etf.providers.mode=provider-sandbox", "etf.push.enabled=true", "etf.otp.mock-enabled=false"}) {
            handover.withPropertyValues(override).run(context -> assertThat(context).hasFailed());
        }
        for (String override : new String[]{"spring.datasource.username=borrower_dev_operator",
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:55438/etf_borrower_dev",
                "spring.profiles.active=prod", "etf.loan-servicing.synthetic-enabled=false",
                "spring.flyway.enabled=true"}) {
            payments.withPropertyValues(override).run(context -> assertThat(context).hasFailed());
        }
    }

    @Test
    void localRequiresAnIsolatedDatabaseAndSeparateKeyWithFlywayDisabled() {
        String key = "local-test-fixture-key-for-guard-only";
        var local = runner.withPropertyValues("spring.profiles.active=local", "etf.otp.mock-enabled=true",
                "server.address=127.0.0.1", "spring.jpa.hibernate.ddl-auto=validate",
                "spring.flyway.enabled=false", "etf.otp.development-key=" + key,
                "spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/etf_loans_device");
        local.run(context -> assertThat(context).hasNotFailed());
        local.withPropertyValues("spring.flyway.enabled=true").run(context -> assertThat(context).hasFailed());
        local.withPropertyValues("ETF_OTP_KEY=" + key).run(context -> assertThat(context).hasFailed());
        local.withPropertyValues("spring.datasource.url=jdbc:postgresql://127.0.0.1:5432/other")
                .run(context -> assertThat(context).hasFailed());
        local.withPropertyValues("spring.datasource.hikari.jdbc-url=jdbc:postgresql://127.0.0.1:5432/other")
                .run(context -> assertThat(context).hasFailed());
    }
}
