package com.etfloans.backend.service;

import java.util.UUID;

/** Provider receipts stay on the server. A live Aadhaar adapter would use hosted DigiLocker consent and a verified callback. */
public interface VerificationProvider {
    enum Kind { face, aadhaar, bank }

    boolean synthetic();

    boolean complete(Kind kind, UUID attemptId);
}
