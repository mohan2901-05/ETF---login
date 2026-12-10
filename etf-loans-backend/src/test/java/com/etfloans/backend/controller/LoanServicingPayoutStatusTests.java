package com.etfloans.backend.controller;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

class LoanServicingPayoutStatusTests {
    @Test
    void projectsOnlyBorrowerFacingStatesAndKeepsV9Unchanged() {
        assertNull(LoanServicingController.sandboxStatus(null));
        for (var state : new String[]{"authorized", "submitting", "uncertain", "pending"}) {
            assertEquals("pending", LoanServicingController.sandboxStatus(state));
        }
        assertEquals("successful", LoanServicingController.sandboxStatus("confirmed"));
        assertEquals("failed", LoanServicingController.sandboxStatus("failed"));
        assertEquals("failed", LoanServicingController.sandboxStatus("rejected"));
        assertEquals("reversed", LoanServicingController.sandboxStatus("reversed"));
    }
}
