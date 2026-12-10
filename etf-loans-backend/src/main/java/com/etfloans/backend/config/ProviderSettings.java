package com.etfloans.backend.config;

import org.springframework.core.env.Environment;

import java.time.Duration;
import java.util.EnumMap;
import java.util.Map;

/** Validated startup metadata. Credentials are never retained in this object. */
public final class ProviderSettings {
    public enum Mode { SYNTHETIC, SANDBOX, PRODUCTION }

    public enum Product {
        TWILIO("twilio"), CASHFREE_SECURE_ID("cashfree-secure-id"), CASHFREE_PAYMENTS("cashfree-payments"),
        CASHFREE_PAYOUTS("cashfree-payouts"), FIREBASE("firebase");

        private final String key;

        Product(String key) {
            this.key = key;
        }
    }

    public record Timeouts(Duration connect, Duration request) {}

    private static final String ROOT = "etf.providers.";
    private static final String CREDENTIAL = "[!-~]{1,512}";
    private final Mode mode;
    private final Map<Product, Timeouts> enabledProducts;

    private ProviderSettings(Mode mode, Map<Product, Timeouts> enabledProducts) {
        this.mode = mode;
        this.enabledProducts = Map.copyOf(enabledProducts);
    }

    public Mode mode() {
        return mode;
    }

    public Map<Product, Timeouts> enabledProducts() {
        return enabledProducts;
    }

    static String twilioPrefix(Mode mode) {
        return ROOT + (mode == Mode.SANDBOX ? "provider-sandbox" : "production") + ".twilio.";
    }

    // AuthenticationEnvironment first enforces exactly one supported Spring profile.
    static ProviderSettings load(Environment environment) {
        String profile = environment.getActiveProfiles()[0];
        String defaultMode = switch (profile) {
            case "local", "test" -> "synthetic";
            case "qa" -> "provider-sandbox";
            default -> "production";
        };
        String selected = read(environment, ROOT + "mode", defaultMode);
        if (!selected.equals(defaultMode) && !(profile.equals("local") && selected.equals("provider-sandbox"))) {
            throw invalid(ROOT + "mode", "is incompatible with the active Spring profile");
        }
        Mode mode = switch (selected) {
            case "synthetic" -> Mode.SYNTHETIC;
            case "provider-sandbox" -> Mode.SANDBOX;
            default -> Mode.PRODUCTION;
        };
        Map<Product, Timeouts> products = new EnumMap<>(Product.class);
        Map<Product, String> cashfreeSecrets = new EnumMap<>(Product.class);
        for (Product product : Product.values()) {
            String active = ROOT + selected + "." + product.key + ".";
            for (String scope : new String[]{"provider-sandbox", "production"}) {
                String enabledKey = ROOT + scope + "." + product.key + ".enabled";
                if (!scope.equals(selected) && enabled(environment, enabledKey)) {
                    throw invalid(enabledKey, "requires the matching provider mode");
                }
            }
            if (mode == Mode.SYNTHETIC || !enabled(environment, active + "enabled")) {
                continue;
            }
            switch (product) {
                case TWILIO -> {
                    require(environment, active + "account-sid", "AC[0-9a-fA-F]{32}");
                    require(environment, active + "api-key-sid", "SK[0-9a-fA-F]{32}");
                    require(environment, active + "api-key-secret", CREDENTIAL);
                    require(environment, active + "verify-service-sid", "VA[0-9a-fA-F]{32}");
                    if (mode == Mode.SANDBOX) {
                        require(environment, active + "trial-recipient", "\\+91[6-9][0-9]{9}");
                    }
                }
                case CASHFREE_SECURE_ID, CASHFREE_PAYMENTS, CASHFREE_PAYOUTS -> {
                    require(environment, active + "client-id", CREDENTIAL);
                    String secret = require(environment, active + "client-secret", CREDENTIAL);
                    if (cashfreeSecrets.containsValue(secret)) {
                        throw invalid(active + "client-secret", "must be distinct for each Cashfree product");
                    }
                    cashfreeSecrets.put(product, secret);
                }
                case FIREBASE -> require(environment, active + "project-id", "[a-z][a-z0-9-]{4,28}[a-z0-9]");
            }
            int connect = milliseconds(environment, active + "connect-timeout-ms", "3000");
            int request = milliseconds(environment, active + "request-timeout-ms", "10000");
            if (request < connect) {
                throw invalid(active + "request-timeout-ms", "must be at least the connect timeout");
            }
            products.put(product, new Timeouts(Duration.ofMillis(connect), Duration.ofMillis(request)));
        }
        return new ProviderSettings(mode, products);
    }

    private static boolean enabled(Environment environment, String key) {
        return switch (read(environment, key, "false")) {
            case "true" -> true;
            case "false" -> false;
            default -> throw invalid(key, "must be true or false");
        };
    }

    private static String require(Environment environment, String key, String pattern) {
        String value = read(environment, key, "");
        if (!value.matches(pattern)) {
            throw invalid(key, "is missing or has an invalid format");
        }
        return value;
    }

    private static int milliseconds(Environment environment, String key, String defaultValue) {
        String value = read(environment, key, defaultValue);
        if (value.matches("[0-9]{3,5}")) {
            int duration = Integer.parseInt(value);
            if (duration >= 100 && duration <= 30_000) {
                return duration;
            }
        }
        throw invalid(key, "must be between 100 and 30000 milliseconds");
    }

    private static String read(Environment environment, String key, String defaultValue) {
        try {
            return environment.getProperty(key, defaultValue);
        } catch (IllegalArgumentException invalidProperty) {
            throw invalid(key, "could not be resolved");
        }
    }

    private static IllegalStateException invalid(String key, String reason) {
        return new IllegalStateException(key + " " + reason);
    }
}
