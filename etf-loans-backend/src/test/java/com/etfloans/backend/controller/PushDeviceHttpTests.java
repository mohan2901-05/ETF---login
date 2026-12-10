package com.etfloans.backend.controller;

import com.etfloans.backend.config.SecurityConfig;
import com.etfloans.backend.model.UserSessions;
import com.etfloans.backend.service.OtpAuthenticationService;
import com.etfloans.backend.service.PushDeviceService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.time.LocalDateTime;
import java.util.UUID;

import static org.mockito.Mockito.*;
import static org.springframework.http.MediaType.APPLICATION_JSON;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@WebMvcTest(controllers = PushDeviceController.class, properties = "etf.push.enabled=true")
@ActiveProfiles("local")
@Import(SecurityConfig.class)
class PushDeviceHttpTests {
    private static final String PATH = "/api/borrower/push-device";
    @Autowired MockMvc mvc;
    @MockitoBean OtpAuthenticationService auth;
    @MockitoBean PushDeviceService devices;

    @Test
    void anonymousAndInvalidBearerCannotRegister() throws Exception {
        mvc.perform(put(PATH).contentType(APPLICATION_JSON).content("{\"token\":\"mock-fcm\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get(PATH).header("Authorization", "Bearer invalid")).andExpect(status().isUnauthorized());
        verifyNoInteractions(devices);
    }

    @Test
    void bindsToAuthenticatedSessionAndReturnsOnlyGeneration() throws Exception {
        var owner = UUID.randomUUID();
        var session = UUID.randomUUID();
        var generation = UUID.randomUUID();
        var bearer = "Bearer mock-session";
        when(auth.validateSession(bearer)).thenReturn(
                new UserSessions(session, owner, "mock-hash", LocalDateTime.now().plusHours(1), null, null));
        when(devices.register(owner, session, "mock-fcm", null)).thenReturn(generation);
        when(devices.generation(owner, session)).thenReturn(generation);
        mvc.perform(put(PATH).header("Authorization", bearer).contentType(APPLICATION_JSON)
                        .content("{\"token\":\"mock-fcm\",\"userId\":\"" + UUID.randomUUID() + "\"}"))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.generation").value(generation.toString()))
                .andExpect(jsonPath("$.token").doesNotExist());
        mvc.perform(get(PATH).header("Authorization", bearer))
                .andExpect(status().isOk()).andExpect(jsonPath("$.generation").value(generation.toString()));
        mvc.perform(delete(PATH).header("Authorization", bearer).param("generation", generation.toString()))
                .andExpect(status().isNoContent());
        verify(devices).deregister(owner, session, generation);
    }
}
