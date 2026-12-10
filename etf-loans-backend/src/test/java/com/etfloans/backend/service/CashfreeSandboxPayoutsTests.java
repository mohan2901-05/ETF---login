package com.etfloans.backend.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.mockito.ArgumentCaptor;

import java.io.IOException;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

class CashfreeSandboxPayoutsTests {
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final String TRANSFER = """
            {"transfer_id":"ETF1","cf_transfer_id":"101","beneficiary_details":{"beneficiary_id":"BENE1"},
             "transfer_amount":100.01,"status":"%s","status_code":"%s","updated_on":"2026-12-09T00:00:00Z"}
            """;

    @ParameterizedTest
    @CsvSource({"SUCCESS,COMPLETED,confirmed", "SUCCESS,SENT_TO_BENEFICIARY,pending", "RECEIVED,RECEIVED,pending",
            "PENDING,PENDING,pending", "FAILED,CONNECTION_TIMEOUT,failed", "REJECTED,INVALID_BENEFICIARY_CODE,rejected",
            "REJECTED,DUPLICATE_TRANSFER,uncertain", "REVERSED,BENE_BANK_DECLINED,reversed", "OTHER,UNKNOWN,uncertain"})
    void usesBothStatusFields(String status, String code, String expected) throws Exception {
        assertEquals(expected, CashfreeSandboxPayouts.parseStatus(JSON.readTree(TRANSFER.formatted(status, code)),
                "ETF1", "BENE1", 10001).state());
    }

    @Test
    void rejectsMismatchedOwnershipReferenceAndExactPaise() throws Exception {
        var body = JSON.readTree(TRANSFER.formatted("SUCCESS", "COMPLETED"));
        assertThrows(IOException.class, () -> CashfreeSandboxPayouts.parseStatus(body, "ETF2", "BENE1", 10001));
        assertThrows(IOException.class, () -> CashfreeSandboxPayouts.parseStatus(body, "ETF1", "BENE2", 10001));
        assertThrows(IOException.class, () -> CashfreeSandboxPayouts.parseStatus(body, "ETF1", "BENE1", 10000));
    }

    @Test
    void acceptsOffsetlessSandboxVersionTimestamp() throws Exception {
        var body = JSON.readTree(TRANSFER.formatted("SUCCESS", "COMPLETED").replace("00:00:00Z", "00:00:00"));
        assertEquals("confirmed", CashfreeSandboxPayouts.parseStatus(body, "ETF1", "BENE1", 10001).state());
    }

    @Test
    void submissionTimeoutIsFollowedByStatusLookupOnSameReference() throws Exception {
        var http = mock(HttpClient.class);
        when(http.send(any(), org.mockito.ArgumentMatchers.<HttpResponse.BodyHandler<String>>any()))
                .thenThrow(new HttpTimeoutException("fixture")).thenReturn(reply(200, TRANSFER.formatted("SUCCESS", "COMPLETED")));
        var client = new CashfreeSandboxPayouts(http, "fixture", "fixture");
        assertThrows(IOException.class, () -> client.submit("ETF1", "BENE1", 10001));
        assertEquals("confirmed", client.lookup("ETF1", "BENE1", 10001).state());
        var requests = ArgumentCaptor.forClass(HttpRequest.class);
        verify(http, times(2)).send(requests.capture(), any());
        assertEquals("POST", requests.getAllValues().get(0).method());
        assertEquals("https://sandbox.cashfree.com/payout/transfers?transfer_id=ETF1", requests.getValue().uri().toString());
        assertEquals("2024-01-01", requests.getValue().headers().firstValue("x-api-version").orElseThrow());
    }

    @Test
    void beneficiaryCreationIsVerifiedByReadback() throws Exception {
        var http = mock(HttpClient.class);
        var missing = reply(404, "{\"code\":\"beneficiary_not_found\"}");
        var created = reply(201, "{}");
        var verified = reply(200, """
                        {"beneficiary_id":"BENE1","beneficiary_status":"VERIFIED","beneficiary_instrument_details":
                          {"bank_account_number":"000890289871772","bank_ifsc":"SCBL0036078"}}
                        """);
        when(http.send(any(), org.mockito.ArgumentMatchers.<HttpResponse.BodyHandler<String>>any()))
                .thenReturn(missing, created, verified);
        new CashfreeSandboxPayouts(http, "fixture", "fixture").ensureBeneficiary("BENE1");
        var requests = ArgumentCaptor.forClass(HttpRequest.class);
        verify(http, times(3)).send(requests.capture(), any());
        assertEquals("POST", requests.getAllValues().get(1).method());
        assertEquals("/payout/beneficiary", requests.getAllValues().get(1).uri().getPath());
        assertEquals("beneficiary_id=BENE1", requests.getValue().uri().getQuery());
    }

    @SuppressWarnings("unchecked")
    private static HttpResponse<String> reply(int status, String body) {
        HttpResponse<String> response = mock(HttpResponse.class);
        when(response.statusCode()).thenReturn(status);
        when(response.body()).thenReturn(body);
        return response;
    }
}
