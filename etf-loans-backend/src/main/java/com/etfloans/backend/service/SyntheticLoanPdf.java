package com.etfloans.backend.service;

import com.etfloans.backend.dto.LoanQuotationDtos.Quote;
import org.apache.pdfbox.pdmodel.PDDocument;
import org.apache.pdfbox.pdmodel.PDPage;
import org.apache.pdfbox.pdmodel.PDPageContentStream;
import org.apache.pdfbox.pdmodel.common.PDRectangle;
import org.apache.pdfbox.pdmodel.font.PDType0Font;

import java.awt.Color;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.Objects;

final class SyntheticLoanPdf {
    private static final Color GREEN = new Color(10, 46, 27);
    private static final Color RULE = new Color(214, 224, 216);

    private SyntheticLoanPdf() {}

    static byte[] create(Quote quote, LocalDate proceedsDate, BigDecimal apr, String version, boolean agreement) {
        String title = agreement ? "Loan agreement" : "Key Facts Statement";
        try (var document = new PDDocument(); var buffer = new ByteArrayOutputStream();
             var fontFile = Objects.requireNonNull(SyntheticLoanPdf.class.getResourceAsStream("/pdf/DMSans.ttf"))) {
            var font = PDType0Font.load(document, fontFile);
            document.getDocumentInformation().setTitle(title + " | ETF Loans synthetic test");
            try (var page = new Sheet(document, font, title)) {
                page.row("Quote reference", quote.id().toString());
                page.row("Document version", version);
                page.row("Pricing version", quote.pricingVersion());
                if (agreement) {
                    page.section("1. Parties and purpose", "ETF Loans synthetic test service and the authenticated test borrower.",
                            "Submitting records consent for local testing only. No funds are sent.");
                    page.heading("2. Loan and disbursement");
                }
                page.row("Principal", money(quote.principalPaise()));
                page.row("Proceeds", money(quote.netProceedsPaise()));
                page.row("Assumed proceeds date", proceedsDate.toString());
                page.row("Term", quote.months() + " months");
                if (agreement) page.heading("3. Interest and fees");
                page.row("Monthly flat rate", quote.monthlyFlatRatePercent() + "%");
                page.row("Effective APR (Actual/365)", apr.toPlainString() + "%");
                page.row("Total interest", money(quote.interestPaise()));
                for (var charge : quote.charges()) page.row(charge.label(), money(charge.amountPaise()));
                if (agreement) page.heading("4. Repayment");
                page.row("Monthly EMI", money(quote.regularEmiPaise()));
                page.row("Final EMI", money(quote.finalEmiPaise()));
                page.row("Total repayment", money(quote.totalRepaymentPaise()));
                page.heading("Repayment schedule");
                for (var item : quote.schedule()) {
                    page.row(item.number() + "   " + item.dueDate(), money(item.amountPaise()));
                }
                if (agreement) {
                    page.section("5. Servicing and consent", "Cooling-off, prepayment, late charges, collections and complaints do",
                            "not apply to this simulation. Consent covers this exact document and",
                            "the Key Facts Statement. No binding loan is created.");
                } else {
                    page.section("Synthetic terms", "APR discounts the dated installments against assumed net proceeds.",
                            "No funds are sent. This is a non-binding local test document.");
                }
            }
            document.save(buffer);
            return buffer.toByteArray();
        } catch (IOException error) {
            throw new UncheckedIOException("Synthetic loan PDF generation failed", error);
        }
    }

    private static String money(long paise) {
        String decimal = BigDecimal.valueOf(paise, 2).toPlainString();
        int point = decimal.indexOf('.');
        String digits = decimal.substring(0, point);
        if (digits.length() > 3) {
            int split = digits.length() - 3;
            digits = digits.substring(0, split).replaceAll("(?<=\\d)(?=(\\d{2})+$)", ",") + "," + digits.substring(split);
        }
        return "₹" + digits + (paise % 100 == 0 ? "" : decimal.substring(point));
    }

    private static final class Sheet implements AutoCloseable {
        private final PDDocument document;
        private final PDType0Font font;
        private final String title;
        private PDPageContentStream stream;
        private float y;

        Sheet(PDDocument document, PDType0Font font, String title) throws IOException {
            this.document = document;
            this.font = font;
            this.title = title;
            newPage();
        }

        private void newPage() throws IOException {
            if (stream != null) stream.close();
            var page = new PDPage(PDRectangle.A4);
            document.addPage(page);
            stream = new PDPageContentStream(document, page);
            stream.setNonStrokingColor(GREEN);
            stream.addRect(0, 744, page.getMediaBox().getWidth(), 98);
            stream.fill();
            text("ETF Loans", 42, 806, 12, Color.WHITE);
            text("Synthetic test document", 450, 806, 9, Color.WHITE);
            text(title, 42, 776, 20, Color.WHITE);
            text("Synthetic test document | Non-binding", 42, 37, 9, GREEN);
            text(Integer.toString(document.getNumberOfPages()), 535, 37, 9, GREEN);
            y = 716;
        }

        private void room(float height) throws IOException {
            if (y - height < 65) newPage();
        }

        void row(String label, String value) throws IOException {
            room(19);
            text(label, 42, y, 10, GREEN);
            text(value, 553 - font.getStringWidth(value) / 100, y, 10, GREEN);
            stream.setStrokingColor(RULE);
            stream.moveTo(42, y - 7);
            stream.lineTo(553, y - 7);
            stream.stroke();
            y -= 19;
        }

        void heading(String heading) throws IOException {
            room(62);
            y -= 7;
            text(heading, 42, y, 13, GREEN);
            y -= 20;
        }

        void section(String heading, String... lines) throws IOException {
            room(Math.max(62, 27 + 15 * lines.length + 5));
            heading(heading);
            for (String line : lines) {
                text(line, 42, y, 10, GREEN);
                y -= 15;
            }
            y -= 5;
        }

        private void text(String value, float x, float baseline, float size, Color color) throws IOException {
            stream.setNonStrokingColor(color);
            stream.beginText();
            stream.setFont(font, size);
            stream.newLineAtOffset(x, baseline);
            stream.showText(value);
            stream.endText();
        }

        @Override
        public void close() throws IOException { if (stream != null) stream.close(); }
    }
}
