package com.etfloans.backend.service;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

import java.util.UUID;

@Component
@Profile({"local & !test & !prod & !production", "test & !local & !prod & !production"})
@ConditionalOnProperty(name = "etf.verification.synthetic-enabled", havingValue = "true")
final class SyntheticVerificationProvider implements VerificationProvider {
    private enum Scenario { pass, fail }
    private final Scenario scenario;

    SyntheticVerificationProvider(@Value("${etf.verification.synthetic-scenario:pass}") String scenario) {
        this.scenario = Scenario.valueOf(scenario);
    }

    @Override
    public boolean synthetic() { return true; }

    @Override
    public boolean complete(Kind kind, UUID attemptId) {
        return scenario == Scenario.pass;
    }
}
