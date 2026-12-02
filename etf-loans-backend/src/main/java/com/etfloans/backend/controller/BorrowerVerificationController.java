package com.etfloans.backend.controller;

import com.etfloans.backend.dto.ErrorResponse;
import com.etfloans.backend.service.BorrowerVerificationService;
import com.etfloans.backend.service.BorrowerVerificationService.Address;
import com.etfloans.backend.service.BorrowerVerificationService.Result;
import com.etfloans.backend.service.VerificationProvider.Kind;
import com.fasterxml.jackson.databind.JsonNode;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

import java.util.Set;
import java.util.UUID;

@RestController
@RequestMapping("/api/borrower/loans/offers/{offer}/verification")
public class BorrowerVerificationController {
    private final BorrowerVerificationService verification;

    public BorrowerVerificationController(BorrowerVerificationService verification) {
        this.verification = verification;
    }

    @GetMapping
    ResponseEntity<?> checklist(@AuthenticationPrincipal UUID owner, @PathVariable UUID offer) {
        return noStore(verification.checklist(owner, offer));
    }

    @PostMapping("/{kind}/attempts")
    ResponseEntity<Result> start(@AuthenticationPrincipal UUID owner, @PathVariable UUID offer,
                                 @PathVariable Kind kind, @RequestHeader("Idempotency-Key") UUID key,
                                 @RequestBody JsonNode body) {
        exactFields(body, kind == Kind.bank ? Set.of("consentVersion", "fixture") : Set.of("consentVersion"));
        var version = body.path("consentVersion");
        if (!version.isIntegralNumber() || !version.canConvertToInt()) throw invalid();
        if (kind == Kind.bank && !"demo-bank-v1".equals(body.path("fixture").textValue())) throw invalid();
        return noStore(verification.start(owner, offer, kind, key, version.intValue()));
    }

    @PostMapping("/face/attempts/{id}/complete")
    ResponseEntity<Result> completeFace(@AuthenticationPrincipal UUID owner, @PathVariable UUID offer, @PathVariable UUID id,
                                        @RequestBody(required = false) JsonNode body) {
        if (body != null) throw invalid();
        return noStore(verification.completeFace(owner, offer, id));
    }

    @GetMapping("/aadhaar")
    ResponseEntity<Result> aadhaar(@AuthenticationPrincipal UUID owner, @PathVariable UUID offer) {
        return noStore(verification.readAadhaar(owner, offer));
    }

    @GetMapping("/address")
    ResponseEntity<?> address(@AuthenticationPrincipal UUID owner, @PathVariable UUID offer) {
        var address = verification.readAddress(owner, offer);
        return address == null ? empty() : noStore(address);
    }

    @PutMapping("/address")
    ResponseEntity<Void> saveAddress(@AuthenticationPrincipal UUID owner, @PathVariable UUID offer, @RequestBody JsonNode body) {
        exactFields(body, Set.of("street", "city", "state", "pin", "housing", "employer", "role"));
        var pin = field(body, "pin", 6, false);
        var housing = field(body, "housing", 12, false);
        if (!pin.matches("[0-9]{6}") || !Set.of("owned", "rented", "family", "company").contains(housing)) throw invalid();
        verification.saveAddress(owner, offer, new Address(field(body, "street", 200, false), field(body, "city", 80, false),
                field(body, "state", 80, false), pin, housing, field(body, "employer", 120, false), field(body, "role", 120, true)));
        return empty();
    }

    private static String field(JsonNode body, String key, int max, boolean optional) {
        var input = body.path(key);
        if (optional && (input.isMissingNode() || input.isNull())) return null;
        if (!input.isTextual()) throw invalid();
        var text = input.textValue().strip();
        if (text.length() > max || text.chars().anyMatch(Character::isISOControl)) throw invalid();
        if (text.isEmpty()) {
            if (!optional) throw invalid();
            return null;
        }
        return text;
    }

    private static void exactFields(JsonNode body, Set<String> allowed) {
        if (!body.isObject()) throw invalid();
        var names = body.fieldNames();
        while (names.hasNext()) {
            if (!allowed.contains(names.next())) throw invalid();
        }
    }

    private static <T> ResponseEntity<T> noStore(T body) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body);
    }

    private static ResponseEntity<Void> empty() {
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    private static ResponseStatusException invalid() {
        return new ResponseStatusException(HttpStatus.BAD_REQUEST, "Check the verification fields and consent.");
    }

    @ExceptionHandler(ResponseStatusException.class)
    ResponseEntity<ErrorResponse> rejected(ResponseStatusException error) {
        return ResponseEntity.status(error.getStatusCode()).cacheControl(CacheControl.noStore()).body(new ErrorResponse(error.getReason()));
    }

    @ExceptionHandler(HttpMessageNotReadableException.class)
    ResponseEntity<ErrorResponse> malformed() {
        return rejected(invalid());
    }
}
