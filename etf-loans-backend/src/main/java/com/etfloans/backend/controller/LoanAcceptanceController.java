package com.etfloans.backend.controller;

import com.etfloans.backend.dto.ErrorResponse;
import com.etfloans.backend.dto.LoanAcceptanceDtos.*;
import com.etfloans.backend.service.LoanAcceptanceService;
import com.fasterxml.jackson.databind.JsonNode;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Profile;
import org.springframework.http.*;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

import java.util.UUID;

@RestController
@RequestMapping("/api/borrower/loans")
@Profile({"local & !test & !prod & !production", "test & !local & !prod & !production"})
@ConditionalOnProperty(name = "etf.loan-acceptance.synthetic-enabled", havingValue = "true")
public class LoanAcceptanceController {
    private static final CacheControl PRIVATE = CacheControl.noStore().cachePrivate();
    private final LoanAcceptanceService acceptance;

    public LoanAcceptanceController(LoanAcceptanceService acceptance) {
        this.acceptance = acceptance;
    }

    @PostMapping("/quotes/{quote}/documents")
    ResponseEntity<Documents> documents(@AuthenticationPrincipal UUID owner, @PathVariable UUID quote) {
        return result(acceptance.documents(owner, quote));
    }

    @GetMapping("/quotes/{quote}/documents/{kind}")
    ResponseEntity<byte[]> download(@AuthenticationPrincipal UUID owner, @PathVariable UUID quote,
                                    @PathVariable String kind) {
        boolean agreement = switch (kind) {
            case "agreement" -> true;
            case "kfs" -> false;
            default -> throw new ResponseStatusException(HttpStatus.NOT_FOUND);
        };
        byte[] pdf = acceptance.pdf(owner, quote, agreement);
        return ResponseEntity.ok().cacheControl(PRIVATE).contentType(MediaType.APPLICATION_PDF)
                .header(HttpHeaders.CONTENT_DISPOSITION, "attachment; filename=\"etf-" + kind + ".pdf\"")
                .body(pdf);
    }

    @PostMapping(value = "/quotes/{quote}/applications", consumes = MediaType.APPLICATION_JSON_VALUE)
    ResponseEntity<Application> submit(@AuthenticationPrincipal UUID owner, @PathVariable UUID quote,
            @RequestHeader(name = "Idempotency-Key", required = false) String key, @RequestBody JsonNode body) {
        if (!body.isObject() || body.size() != 4 || !body.path("accepted").isBoolean()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Send explicit document consent.");
        }
        var consent = new Consent(body.path("accepted").booleanValue(), body.path("version").textValue(),
                body.path("kfsSha256").textValue(), body.path("agreementSha256").textValue());
        return result(acceptance.submit(owner, quote, key, consent));
    }

    @GetMapping("/applications/latest")
    ResponseEntity<Application> latest(@AuthenticationPrincipal UUID owner) {
        return acceptance.latest(owner).map(LoanAcceptanceController::result)
                .orElseGet(() -> ResponseEntity.noContent().cacheControl(PRIVATE).build());
    }

    @GetMapping("/applications/{reference}")
    ResponseEntity<Application> application(@AuthenticationPrincipal UUID owner, @PathVariable UUID reference) {
        return result(acceptance.application(owner, reference));
    }

    private static <T> ResponseEntity<T> result(T body) {
        return ResponseEntity.ok().cacheControl(PRIVATE).body(body);
    }

    @ExceptionHandler(ResponseStatusException.class)
    ResponseEntity<ErrorResponse> rejected(ResponseStatusException error) {
        return ResponseEntity.status(error.getStatusCode()).cacheControl(PRIVATE)
                .body(new ErrorResponse(error.getReason()));
    }
}
