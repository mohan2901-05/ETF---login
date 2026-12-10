package com.etfloans.backend.config;

import com.etfloans.backend.service.MockOtpDeliveryProvider;
import com.etfloans.backend.service.OtpDeliveryProvider;
import org.springframework.beans.factory.config.BeanFactoryPostProcessor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;

import java.net.URLDecoder;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.Set;
import java.util.regex.Pattern;

@Configuration(proxyBeanMethods = false)
public class AuthenticationEnvironment {
    private static final Set<String> ENVIRONMENTS = Set.of("local", "test", "qa", "prod", "production");
    private static final String[] SYNTHETIC_FEATURES = {
            "pan", "eligibility", "loan-pricing", "verification", "loan-acceptance", "loan-servicing", "payments"
    };
    private static final String DEVICE_DATABASE = "etf_loans_device";
    private static final String ACCEPTANCE_DATABASE = "etf_be06";
    private static final String ACCEPTANCE_URL = "jdbc:postgresql://127.0.0.1:55437/" + ACCEPTANCE_DATABASE;
    private static final String SERVICING_DATABASE = "etf_be07";
    private static final String SERVICING_URL = "jdbc:postgresql://127.0.0.1:55438/" + SERVICING_DATABASE;
    private static final String PAYMENT_DATABASE = "etf_borrower_dev";
    private static final String REHEARSAL_DATABASE = "etf_be08_rehearsal";
    private static final String HANDOVER_DATABASE = "etf_qa_handover";
    public static final String PAYOUT_FIXTURE_DATABASE = "etf_cf05a_fixture";
    public static final int PAYOUT_FIXTURE_PORT = 55450;
    public static final int PUSH_FIXTURE_PORT = 55451;
    private static final String TEST_DATABASE = "etf_phase02_suite";
    private static final String LOCAL_TEST_DATABASE = "etf_phase02_suite_local";
    private static final String QUOTE_TEST_DATABASE = "etf_be04_suite";
    private static final Pattern LOOPBACK = Pattern.compile("jdbc:postgresql://127\\.0\\.0\\.1:[0-9]{1,5}/([a-z0-9_]+)");
    private static final Pattern IN_MEMORY_TEST_DATABASE = Pattern.compile(
            "jdbc:h2:mem:(testdb|otp_provider_suite);DB_CLOSE_DELAY=-1;MODE=PostgreSQL");

    @Bean
    static BeanFactoryPostProcessor authenticationEnvironmentGuard(Environment environment) {
        return factory -> {
            validate(environment);
            ProviderSettings settings = ProviderSettings.load(environment);
            boolean local = isLocal(environment);
            boolean liveOtp = settings.enabledProducts().containsKey(ProviderSettings.Product.TWILIO);
            if (liveOtp || !local && !environment.acceptsProfiles(Profiles.of("test"))) {
                if (environment.getProperty("etf.otp.mock-enabled", Boolean.class, false)
                        || environment.getProperty("etf.demo.enabled", Boolean.class, false)) {
                    throw new IllegalStateException("Live OTP requires mock OTP and demo access to be disabled");
                }
                String[] delivery = factory.getBeanNamesForType(OtpDeliveryProvider.class, true, false);
                if (delivery.length != 1 || factory.isTypeMatch(delivery[0], MockOtpDeliveryProvider.class)) {
                    throw new IllegalStateException(local
                            ? "Provider sandbox requires exactly one non-mock OTP delivery adapter"
                            : "Hosted configuration requires exactly one live OTP delivery adapter");
                }
            }
            factory.registerSingleton("providerSettings", settings);
        };
    }

    static void validate(Environment environment) {
        boolean local = isLocal(environment);
        boolean test = environment.acceptsProfiles(Profiles.of("test & !local & !prod & !production"));
        boolean mock = environment.getProperty("etf.otp.mock-enabled", Boolean.class, false);
        boolean demo = environment.getProperty("etf.demo.enabled", Boolean.class, false);
        boolean acceptance = environment.getProperty("etf.loan-acceptance.synthetic-enabled", Boolean.class, false);
        boolean servicing = environment.getProperty("etf.loan-servicing.synthetic-enabled", Boolean.class, false);
        boolean payments = environment.getProperty("etf.payments.synthetic-enabled", Boolean.class, false);
        boolean payoutFixture = environment.getProperty("etf.payouts.sandbox-servicing-enabled", Boolean.class, false);
        if (payoutFixture && !(local && payments && mock && !demo
                && !environment.getProperty("etf.providers.provider-sandbox.twilio.enabled", Boolean.class, false)
                && !environment.getProperty("etf.local.source-rollback-enabled", Boolean.class, false)
                && ("jdbc:postgresql://127.0.0.1:" + PAYOUT_FIXTURE_PORT + "/" + PAYOUT_FIXTURE_DATABASE)
                        .equals(environment.getProperty("spring.datasource.url"))
                && "borrower_dev_runtime".equals(environment.getProperty("spring.datasource.username")))) {
            throw new IllegalStateException("Payout status requires the isolated local sandbox fixture");
        }
        if (!(local || test)) {
            for (String feature : SYNTHETIC_FEATURES) {
                if (environment.getProperty("etf." + feature + ".synthetic-enabled", Boolean.class, false)) {
                    throw new IllegalStateException("Synthetic features require an isolated local or test profile");
                }
            }
        }
        if (payments && !(local && servicing && acceptance)) {
            throw new IllegalStateException("Synthetic payments require isolated local servicing");
        }
        if (servicing && !(local && acceptance)) {
            throw new IllegalStateException("Synthetic servicing requires isolated local acceptance");
        }
        String datasource = environment.getProperty("spring.datasource.url", "");
        String poolUrl = environment.getProperty("spring.datasource.hikari.jdbc-url", "");
        boolean alternateDatasource = !poolUrl.isBlank()
                || !environment.getProperty("spring.datasource.jndi-name", "").isBlank();
        if ((mock || demo) && !(local || test)) {
            throw new IllegalStateException("Mock OTP and demo access require an isolated local or test profile");
        }
        if (local) {
            String developmentKey = environment.getProperty("etf.otp.development-key", "");
            String role = environment.getProperty("spring.datasource.username");
            boolean sandbox = "provider-sandbox".equals(environment.getProperty("etf.providers.mode"));
            boolean rollback = environment.getProperty("etf.local.source-rollback-enabled", Boolean.class, false);
            String paymentServer = "jdbc:postgresql://127.0.0.1:" + paymentsDatabasePort(rollback) + "/";
            boolean persistentRuntime = datasource.equals(paymentServer + PAYMENT_DATABASE)
                    && "borrower_dev_runtime".equals(role);
            boolean handoverRuntime = !rollback && !sandbox && mock && !demo
                    && !environment.getProperty("etf.push.enabled", Boolean.class, false)
                    && datasource.equals(paymentServer + HANDOVER_DATABASE) && "etf_qa_handover_runtime".equals(role);
            boolean isolated = payoutFixture || isPushFixture(environment) && !rollback
                    || sandbox && persistentRuntime || (payments
                    ? handoverRuntime || persistentRuntime || (!rollback && datasource.equals(paymentServer + REHEARSAL_DATABASE)
                        && "borrower_dev_runtime".equals(role))
                    : servicing
                    ? SERVICING_URL.equals(datasource) && "be07_runtime".equals(environment.getProperty("spring.datasource.username"))
                    : acceptance
                    ? ACCEPTANCE_URL.equals(datasource) && "be06_runtime".equals(environment.getProperty("spring.datasource.username"))
                    : isolatedPostgres(datasource, DEVICE_DATABASE));
            if (alternateDatasource || !isolated || rollback && !persistentRuntime
                    || !"127.0.0.1".equals(environment.getProperty("server.address"))
                    || environment.getProperty("spring.flyway.enabled", Boolean.class, true)
                    || !"validate".equals(environment.getProperty("spring.jpa.hibernate.ddl-auto"))
                    || developmentKey.length() < 32 || developmentKey.isBlank()
                    || developmentKey.equals(environment.getProperty("ETF_OTP_KEY", ""))) {
                throw new IllegalStateException("Local authentication requires an authorized isolated database, loopback, Flyway disabled, schema validation and a separate development OTP key");
            }
        } else if (test) {
            boolean h2 = IN_MEMORY_TEST_DATABASE.matcher(datasource).matches();
            boolean postgres = (isolatedPostgres(datasource, TEST_DATABASE)
                    || ("jdbc:postgresql://127.0.0.1:5432/" + LOCAL_TEST_DATABASE).equals(datasource)
                    || isolatedPostgres(datasource, QUOTE_TEST_DATABASE))
                    && "validate".equals(environment.getProperty("spring.jpa.hibernate.ddl-auto"));
            if (alternateDatasource || (!h2 && !postgres)
                    || !environment.getProperty("spring.flyway.url", "").isBlank()) {
                throw new IllegalStateException("Tests require the in-memory H2 database or the isolated PostgreSQL suite database");
            }
        } else if (environment.acceptsProfiles(Profiles.of("local | test"))
                || usesDevelopmentDatabase(datasource)
                || usesDevelopmentDatabase(poolUrl)
                || usesDevelopmentDatabase(environment.getProperty("spring.flyway.url", ""))) {
            throw new IllegalStateException("Development profiles and authentication databases cannot be shared with other environments");
        }
        String[] profiles = environment.getActiveProfiles();
        if (profiles.length != 1 || !ENVIRONMENTS.contains(profiles[0])) {
            throw new IllegalStateException("Select exactly one ETF environment: local, test, qa or production (prod alias)");
        }
        if (!local && !test) {
            validateHosted(environment, datasource, alternateDatasource);
        }
    }

    private static void validateHosted(Environment environment, String datasource, boolean alternateDatasource) {
        if (alternateDatasource || !datasource.startsWith("jdbc:postgresql://")
                || environment.getProperty("spring.datasource.username", "").isBlank()
                || environment.getProperty("spring.datasource.password", "").isBlank()
                || environment.getProperty("spring.flyway.enabled", Boolean.class, true)
                || !"validate".equals(environment.getProperty("spring.jpa.hibernate.ddl-auto"))) {
            throw new IllegalStateException("Hosted configuration requires explicit PostgreSQL runtime credentials, Flyway disabled and schema validation");
        }
        for (String origin : environment.getProperty("app.cors.allowed-origins", "").split(",", -1)) {
            if (!isHttpsOrigin(origin.trim())) {
                throw new IllegalStateException("Hosted CORS requires explicit HTTPS origins");
            }
        }
        if (isProduction(environment)
                && (!environment.getProperty("server.ssl.enabled", Boolean.class, false)
                || !"none".equalsIgnoreCase(environment.getProperty("server.forward-headers-strategy")))) {
            throw new IllegalStateException("Production requires direct TLS and disabled forwarded-header processing");
        }
    }

    private static boolean isHttpsOrigin(String value) {
        try {
            URI uri = URI.create(value);
            return "https".equalsIgnoreCase(uri.getScheme()) && uri.getHost() != null
                    && uri.getRawUserInfo() == null && uri.getRawPath().isEmpty()
                    && uri.getRawQuery() == null && uri.getRawFragment() == null && uri.getPort() <= 65535;
        } catch (IllegalArgumentException invalidUri) {
            return false;
        }
    }

    static boolean isProduction(Environment environment) {
        return environment.acceptsProfiles(Profiles.of("prod | production"));
    }

    public static boolean isPushFixture(Environment environment) {
        return isLocal(environment) && ("jdbc:postgresql://127.0.0.1:" + PUSH_FIXTURE_PORT + "/" + PAYOUT_FIXTURE_DATABASE)
                .equals(environment.getProperty("spring.datasource.url"))
                && "fcm02_runtime".equals(environment.getProperty("spring.datasource.username"))
                && environment.getProperty("etf.push.enabled", Boolean.class, false);
    }

    public static long otpCooldownSeconds(Environment environment, long standardSeconds) {
        if (!isLocal(environment) || !environment.getProperty("etf.otp.mock-enabled", Boolean.class, false)) {
            return standardSeconds;
        }
        int seconds = environment.getProperty("etf.otp.local-cooldown-seconds", Integer.class, 10);
        if (seconds < 1) {
            throw new IllegalArgumentException("Local OTP cooldown must be positive");
        }
        return seconds;
    }

    public static int paymentsDatabasePort(boolean sourceRollback) {
        return sourceRollback ? 55439 : 5432;
    }

    private static boolean isLocal(Environment environment) {
        return environment.acceptsProfiles(Profiles.of("local & !test & !prod & !production"));
    }

    private static boolean isolatedPostgres(String url, String database) {
        var connection = LOOPBACK.matcher(url);
        return connection.matches() && connection.group(1).equals(database);
    }

    private static boolean usesDevelopmentDatabase(String url) {
        String path = url.split("[?;]", 2)[0];
        String database = URLDecoder.decode(path.substring(path.lastIndexOf('/') + 1), StandardCharsets.UTF_8);
        return DEVICE_DATABASE.equalsIgnoreCase(database) || TEST_DATABASE.equalsIgnoreCase(database)
                || PAYOUT_FIXTURE_DATABASE.equalsIgnoreCase(database)
                || ACCEPTANCE_DATABASE.equalsIgnoreCase(database)
                || SERVICING_DATABASE.equalsIgnoreCase(database)
                || PAYMENT_DATABASE.equalsIgnoreCase(database)
                || REHEARSAL_DATABASE.equalsIgnoreCase(database)
                || HANDOVER_DATABASE.equalsIgnoreCase(database)
                || QUOTE_TEST_DATABASE.equalsIgnoreCase(database) || LOCAL_TEST_DATABASE.equalsIgnoreCase(database)
                || "etf_phase02_migration".equalsIgnoreCase(database) || "etf_phase02_migration_local".equalsIgnoreCase(database)
                || "etf_be01_migration".equalsIgnoreCase(database) || "etf_be03_migration".equalsIgnoreCase(database)
                || "etf_be09_suite".equalsIgnoreCase(database);
    }
}
