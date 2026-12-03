package com.etfloans.backend.service;

import com.etfloans.backend.dto.LoanQuotationDtos.Installment;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.List;

final class SyntheticApr {
    private SyntheticApr() {}

    static BigDecimal percent(LocalDate proceedsDate, long proceeds, List<Installment> installments) {
        if (proceeds <= 0 || installments.isEmpty()) throw new IllegalArgumentException("Invalid proceeds or schedule");
        LocalDate previous = proceedsDate;
        long sum = 0;
        for (var payment : installments) {
            if (payment.amountPaise() <= 0 || !payment.dueDate().isAfter(previous)) {
                throw new IllegalArgumentException("Invalid installment cash flow");
            }
            previous = payment.dueDate();
            sum = Math.addExact(sum, payment.amountPaise());
        }
        if (sum < proceeds) throw new IllegalArgumentException("Invalid total repayment");
        if (sum == proceeds) return new BigDecimal("0.00");

        double low = 0;
        double high = 1;
        while (presentValue(high, proceedsDate, installments) > proceeds) {
            high *= 2;
            if (high > 1_000_000) throw new IllegalArgumentException("APR cannot be bounded");
        }
        for (int iteration = 0; iteration < 80; iteration++) {
            double mid = low + (high - low) / 2;
            if (presentValue(mid, proceedsDate, installments) > proceeds) low = mid;
            else high = mid;
        }
        return BigDecimal.valueOf((low + (high - low) / 2) * 100).setScale(2, RoundingMode.HALF_UP);
    }

    private static double presentValue(double rate, LocalDate proceedsDate, List<Installment> installments) {
        double value = 0;
        for (var payment : installments) {
            double years = ChronoUnit.DAYS.between(proceedsDate, payment.dueDate()) / 365.0;
            value += payment.amountPaise() * Math.exp(-years * Math.log1p(rate));
        }
        return value;
    }
}
