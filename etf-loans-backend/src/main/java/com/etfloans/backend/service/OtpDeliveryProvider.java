package com.etfloans.backend.service;

/** Starts and checks provider-managed OTPs. Raw codes must never be logged. */
public interface OtpDeliveryProvider {

    record Verification(String reference, boolean firstSend) {}

    enum Check { APPROVED, INCORRECT, EXPIRED, ATTEMPTS_EXHAUSTED }

    String name();

    boolean canSendTo(String mobileNumber);

    Verification start(String mobileNumber);

    Check check(String mobileNumber, String reference, String code);
}
