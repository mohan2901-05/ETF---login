package com.etfloans.backend.controller;

import com.etfloans.backend.service.PushDeviceService;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Profile;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestAttribute;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.UUID;

@RestController
@RequestMapping("/api/borrower/push-device")
@Profile("local & !prod & !production")
@ConditionalOnProperty(name = "etf.push.enabled", havingValue = "true")
public class PushDeviceController {
    private final PushDeviceService devices;

    public PushDeviceController(PushDeviceService devices) {
        this.devices = devices;
    }

    record Registration(String token, UUID generation) {
        @Override public String toString() { return "Registration[redacted]"; }
    }
    record Binding(UUID generation) {}

    @GetMapping
    ResponseEntity<Binding> current(@AuthenticationPrincipal UUID owner, @RequestAttribute("etf.sessionId") UUID session) {
        return binding(devices.generation(owner, session));
    }

    @PutMapping
    ResponseEntity<Binding> register(@AuthenticationPrincipal UUID owner, @RequestAttribute("etf.sessionId") UUID session,
                                     @RequestBody Registration registration) {
        return binding(devices.register(owner, session, registration.token(), registration.generation()));
    }

    @DeleteMapping
    ResponseEntity<Void> deregister(@AuthenticationPrincipal UUID owner, @RequestAttribute("etf.sessionId") UUID session,
                                    @RequestParam UUID generation) {
        devices.deregister(owner, session, generation);
        return ResponseEntity.noContent().build();
    }

    private ResponseEntity<Binding> binding(UUID generation) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new Binding(generation));
    }
}
