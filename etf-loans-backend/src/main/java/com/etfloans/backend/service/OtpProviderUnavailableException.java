package com.etfloans.backend.service;

public final class OtpProviderUnavailableException extends RuntimeException {
    public OtpProviderUnavailableException() {
        super("SMS verification is temporarily unavailable. Please try again.");
    }
}
