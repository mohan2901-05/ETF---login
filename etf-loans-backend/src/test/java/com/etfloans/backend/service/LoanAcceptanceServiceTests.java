package com.etfloans.backend.service;

import com.etfloans.backend.dto.LoanAcceptanceDtos.Consent;
import com.etfloans.backend.dto.LoanQuotationDtos.Charge;
import com.etfloans.backend.dto.LoanQuotationDtos.Installment;
import com.etfloans.backend.dto.LoanQuotationDtos.Quote;
import com.etfloans.backend.model.BorrowerProfile;
import com.etfloans.backend.repository.BorrowerProfileRepository;
import com.etfloans.backend.repository.LoanAcceptanceRepository;
import com.etfloans.backend.repository.LoanAcceptanceRepository.Artifact;
import com.etfloans.backend.repository.LoanAcceptanceRepository.Submission;
import com.etfloans.backend.repository.LoanQuotationRepository;
import org.apache.pdfbox.Loader;
import org.apache.pdfbox.rendering.PDFRenderer;
import org.apache.pdfbox.text.PDFTextStripper;
import org.junit.jupiter.api.Test;
import org.springframework.mock.env.MockEnvironment;
import org.springframework.web.server.ResponseStatusException;

import javax.imageio.ImageIO;
import java.math.BigDecimal;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.time.LocalDate;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.stream.IntStream;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

class LoanAcceptanceServiceTests {
    private final UUID owner = UUID.randomUUID();
    private final UUID quoteId = UUID.randomUUID();
    private final UUID offer = UUID.randomUUID();
    private static final String KEY = "application-key";
    private static final LocalDate ISSUE = LocalDate.of(2026, 12, 2);
    private final BorrowerProfileRepository profiles = mock(BorrowerProfileRepository.class);
    private final LoanQuotationRepository quotations = mock(LoanQuotationRepository.class);
    private final LoanQuotationService loans = mock(LoanQuotationService.class);
    private final BorrowerVerificationService checks = mock(BorrowerVerificationService.class);
    private final LoanAcceptanceRepository repository = mock(LoanAcceptanceRepository.class);
    private final LoanAcceptanceService acceptance = new LoanAcceptanceService(
            profiles, quotations, loans, checks, repository, new MockEnvironment());
    private final List<Installment> schedule = IntStream.rangeClosed(1, 6).mapToObj(number ->
            new Installment(number, ISSUE.plusMonths(number), number == 6 ? 933_500 : 933_300, 0, 0)).toList();

    @Test
    void datedAprMatchesIndependentVectors() {
        assertEquals(new BigDecimal("48.43"), SyntheticApr.percent(ISSUE, 5_000_000, schedule));
        assertEquals(new BigDecimal("15.00"), SyntheticApr.percent(ISSUE, 10_000,
                List.of(new Installment(1, ISSUE.plusDays(365), 11_500, 10_000, 1500))));
        assertThrows(IllegalArgumentException.class, () -> SyntheticApr.percent(ISSUE, 100,
                List.of(new Installment(1, ISSUE, 120, 100, 20))));
    }

    @Test
    void generatedPdfsContainAuthoritativeTermsAndNonBindingNotice() throws Exception {
        for (boolean agreement : new boolean[]{false, true}) {
            byte[] bytes = SyntheticLoanPdf.create(quote(), ISSUE, new BigDecimal("48.43"), version(), agreement);
            try (var pdf = Loader.loadPDF(bytes)) {
                var content = new PDFTextStripper().getText(pdf);
                assertTrue(content.contains(agreement ? "Loan agreement" : "Key Facts Statement"), content);
                for (String part : List.of("48.43%", "₹50,000", "₹9,335", "2027-06-02", version(), "Non-binding")) {
                    assertTrue(content.contains(part), part + " missing from PDF: " + content);
                }
                assertTrue(pdf.getNumberOfPages() > 0);
                if (Boolean.getBoolean("etf.be06.render")) {
                    var output = Files.createDirectories(Path.of("target", "be06-pdf"));
                    var stem = agreement ? "agreement" : "kfs";
                    Files.write(output.resolve(stem + ".pdf"), bytes);
                    var renderer = new PDFRenderer(pdf);
                    for (int index = 0; index < pdf.getNumberOfPages(); index++) {
                        ImageIO.write(renderer.renderImageWithDPI(index, 110), "png",
                                output.resolve(stem + "-" + (index + 1) + ".png").toFile());
                    }
                }
            }
        }
    }

    @Test
    void documentMismatchAndMissingVerificationCannotInsert() {
        var artifact = arrange();
        var valid = consent(artifact);
        var mismatch = new Consent(true, valid.version(), "a".repeat(64), valid.agreementSha256());
        assertEquals(409, assertThrows(ResponseStatusException.class,
                () -> acceptance.submit(owner, quoteId, KEY, mismatch)).getStatusCode().value());
        when(checks.checklist(owner, offer)).thenReturn(Map.of());
        assertEquals(422, assertThrows(ResponseStatusException.class,
                () -> acceptance.submit(owner, quoteId, KEY, valid)).getStatusCode().value());
        verify(repository, never()).insertApplication(any(), anyString(), any(), anyString(), any());
    }

    @Test
    void replayReturnsSameApplicationAfterExpiryAndRejectsDifferentPayload() {
        var consent = consent(arrange());
        doAnswer(call -> {
            var submission = new Submission(call.getArgument(4), call.getArgument(2));
            when(repository.byKey(owner, KEY)).thenReturn(Optional.of(submission));
            when(repository.byQuote(owner, quoteId)).thenReturn(Optional.of(submission));
            return null;
        }).when(repository).insertApplication(eq(owner), eq(KEY), any(), eq(version()), any());
        var result = acceptance.submit(owner, quoteId, KEY, consent);
        when(loans.get(owner, quoteId)).thenThrow(new ResponseStatusException(org.springframework.http.HttpStatus.GONE));
        assertEquals(result, acceptance.submit(owner, quoteId, KEY, consent));
        assertEquals(409, assertThrows(ResponseStatusException.class, () -> acceptance.submit(owner, quoteId, KEY,
                new Consent(true, "other-version", consent.kfsSha256(), consent.agreementSha256()))).getStatusCode().value());
        assertEquals(409, assertThrows(ResponseStatusException.class,
                () -> acceptance.submit(owner, quoteId, "other-key", consent)).getStatusCode().value());
        verify(repository, times(1)).insertApplication(eq(owner), eq(KEY), any(), eq(version()), any());
    }

    @Test
    void staleQuotesAndForeignAccountsCannotReadOrSubmit() {
        var consent = consent(arrange());
        var foreign = UUID.randomUUID();
        when(profiles.lockByUserId(foreign)).thenReturn(Optional.of(mock(BorrowerProfile.class)));
        when(loans.get(foreign, quoteId)).thenThrow(new ResponseStatusException(org.springframework.http.HttpStatus.NOT_FOUND));
        when(loans.get(owner, quoteId)).thenThrow(new ResponseStatusException(org.springframework.http.HttpStatus.GONE));
        assertEquals(410, assertThrows(ResponseStatusException.class,
                () -> acceptance.submit(owner, quoteId, KEY, consent)).getStatusCode().value());
        assertEquals(404, assertThrows(ResponseStatusException.class,
                () -> acceptance.submit(foreign, quoteId, KEY, consent)).getStatusCode().value());
        assertEquals(404, assertThrows(ResponseStatusException.class,
                () -> acceptance.pdf(foreign, quoteId, false)).getStatusCode().value());
        assertEquals(404, assertThrows(ResponseStatusException.class,
                () -> acceptance.application(foreign, UUID.randomUUID())).getStatusCode().value());
        verify(repository, never()).insertApplication(any(), anyString(), any(), anyString(), any());
    }

    private Artifact arrange() {
        when(profiles.lockByUserId(owner)).thenReturn(Optional.of(mock(BorrowerProfile.class)));
        when(loans.get(owner, quoteId)).thenReturn(quote());
        when(checks.checklist(owner, offer)).thenReturn(Map.of("pan", check("profile"), "face", check("synthetic"),
                "aadhaar", check("synthetic"), "bank", check("synthetic"), "address", check("self-declared")));
        byte[] kfs = {1, 2};
        byte[] agreement = {3, 4};
        var artifact = new Artifact(version(), new BigDecimal("48.43"), kfs, LoanAcceptanceService.digest(kfs),
                agreement, LoanAcceptanceService.digest(agreement));
        when(repository.documents(owner, quoteId)).thenReturn(Optional.of(artifact));
        return artifact;
    }

    private Quote quote() {
        return new Quote(quoteId, offer, "synthetic-flat-v1", Instant.now().plusSeconds(600), 5_000_000, 6,
                5_600_000, 600_000, 5_000_000, 933_300, 933_500, 2, ISSUE.plusMonths(1),
                List.of(new Charge("Processing fee", 0)), schedule);
    }

    private static Consent consent(Artifact artifact) {
        var hex = HexFormat.of();
        return new Consent(true, artifact.version(), hex.formatHex(artifact.kfsHash()),
                hex.formatHex(artifact.agreementHash()));
    }

    private static String version() { return LoanAcceptanceService.POLICY_VERSION; }

    private static BorrowerVerificationService.Check check(String source) {
        return new BorrowerVerificationService.Check("completed", false, source, null);
    }
}
