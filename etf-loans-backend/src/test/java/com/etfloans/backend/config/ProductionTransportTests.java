package com.etfloans.backend.config;

import com.etfloans.backend.controller.HealthController;
import com.etfloans.backend.service.OtpAuthenticationService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import javax.sql.DataSource;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = HealthController.class, properties = "CORS_ALLOWED_ORIGINS=https://app.example.invalid")
@Import(SecurityConfig.class)
@ActiveProfiles("production")
class ProductionTransportTests {
    @Autowired private MockMvc mvc;
    @MockitoBean private DataSource datasource;
    @MockitoBean private OtpAuthenticationService authentication;

    @Test
    void plainHttpIsRejectedEvenWithForwardedHttpsHeaders() throws Exception {
        mvc.perform(get("/api/health").header("X-Forwarded-Proto", "https")
                        .header("Forwarded", "proto=https"))
                .andExpect(status().isForbidden());
    }

    @Test
    void secureRequestsReachAuthentication() throws Exception {
        mvc.perform(get("/api/auth/me").secure(true)).andExpect(status().isUnauthorized());
    }
}
