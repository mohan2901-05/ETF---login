package com.etfloans.backend.config;

import com.etfloans.backend.controller.HealthController;
import com.etfloans.backend.service.OtpAuthenticationService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.transaction.CannotCreateTransactionException;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.SQLException;

import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@WebMvcTest(controllers = HealthController.class, properties = "CORS_ALLOWED_ORIGINS=http://localhost:3000")
@Import(SecurityConfig.class)
class DatabaseReadinessTests {
    @Autowired MockMvc mvc;
    @MockitoBean DataSource dataSource;
    @MockitoBean OtpAuthenticationService authentication;

    @Test
    void readinessTransitionsFromDownToUpWithoutRevealingDatabaseDetails() throws Exception {
        Connection live = mock(Connection.class);
        when(live.isValid(2)).thenReturn(true);
        when(dataSource.getConnection()).thenThrow(new SQLException("private connection details", "08006")).thenReturn(live);
        mvc.perform(get("/api/health")).andExpect(status().isServiceUnavailable())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.status").value("down"))
                .andExpect(jsonPath("$.message").doesNotExist());
        mvc.perform(get("/api/health")).andExpect(status().isOk()).andExpect(jsonPath("$.status").value("up"));
        verify(live).close();
    }

    @Test
    void bearerDatabaseFailureReturnsControlledUnavailableBeforeAuthorization() throws Exception {
        when(authentication.validateSession("Bearer fixture")).thenThrow(new CannotCreateTransactionException(
                "private transaction details", new SQLException("private connection details", "57P03")));
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer fixture"))
                .andExpect(status().isServiceUnavailable())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("""
                        {"message":"Database temporarily unavailable. Please try again."}
                        """));
    }

    @Test
    void unrelatedDatabaseErrorsAreNotMisclassifiedAsAvailabilityFailures() {
        var error = new DataIntegrityViolationException("constraint", new SQLException("unique", "23505"));
        assertThrows(DataIntegrityViolationException.class, () -> new GlobalExceptionHandler().handleDatabaseUnavailable(error));
    }
}
