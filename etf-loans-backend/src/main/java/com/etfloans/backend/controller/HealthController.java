package com.etfloans.backend.controller;

import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.HashMap;
import java.util.Map;
import java.sql.SQLException;
import javax.sql.DataSource;

@RestController
@RequestMapping("/api/health")
public class HealthController {
    private final Environment environment;
    private final DataSource dataSource;

    public HealthController(Environment environment, DataSource dataSource) {
        this.environment = environment;
        this.dataSource = dataSource;
    }

    @GetMapping
    public ResponseEntity<Map<String, String>> healthCheck() {
        Map<String, String> status = new HashMap<>();
        boolean ready = databaseReady();
        status.put("status", ready ? "up" : "down");
        status.put("service", "etf-loans-backend");
        status.put("version", "1.0.0");
        if (environment.acceptsProfiles(Profiles.of("local & !test & !prod & !production"))
                && environment.getProperty("etf.pan.synthetic-enabled", Boolean.class, false)
                && environment.getProperty("etf.eligibility.synthetic-enabled", Boolean.class, false)
                && environment.getProperty("etf.loan-pricing.synthetic-enabled", Boolean.class, false)
                && !environment.getProperty("etf.demo.enabled", Boolean.class, false)) {
            if (environment.getProperty("etf.payouts.sandbox-servicing-enabled", Boolean.class, false)) {
                status.put("mode", "local-payouts-sandbox");
            } else if (environment.getProperty("etf.providers.provider-sandbox.twilio.enabled", Boolean.class, false)) {
                status.put("mode", "local-hybrid");
            } else if (environment.getProperty("etf.otp.mock-enabled", Boolean.class, false)) {
                status.put("mode", "local-synthetic");
            }
        }
        return ResponseEntity.status(ready ? HttpStatus.OK : HttpStatus.SERVICE_UNAVAILABLE)
                .cacheControl(CacheControl.noStore()).body(status);
    }

    private boolean databaseReady() {
        try (var connection = dataSource.getConnection()) {
            return connection.isValid(2);
        } catch (SQLException error) {
            return false;
        }
    }
}
