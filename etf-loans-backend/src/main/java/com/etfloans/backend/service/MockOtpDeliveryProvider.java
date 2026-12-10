package com.etfloans.backend.service;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;
import org.springframework.context.annotation.Profile;

/**
 * Development-only delivery provider. When mock mode is enabled the OTP is
 * surfaced to the client through the send response (developmentOtp field)
 * rather than being sent by SMS. The raw code is never logged here.
 */
@Component
@Profile({"local & !test & !prod & !production", "test & !local & !prod & !production"})
@ConditionalOnProperty(name = "etf.providers.provider-sandbox.twilio.enabled", havingValue = "false", matchIfMissing = true)
public class MockOtpDeliveryProvider implements OtpDeliveryProvider {

    @Override
    public String name() {
        return "mock";
    }

    @Override
    public boolean canSendTo(String mobileNumber) {
        return true;
    }

    @Override
    public Verification start(String mobileNumber) {
        throw new UnsupportedOperationException("Synthetic OTPs are issued locally.");
    }

    @Override
    public Check check(String mobileNumber, String reference, String code) {
        throw new UnsupportedOperationException("Synthetic OTPs are checked locally.");
    }
}
