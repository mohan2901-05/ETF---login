import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:etf_loans/theme/theme_config.dart';

String formatBorrowerDate(DateTime date) =>
    DateFormat('d MMM yyyy', 'en_US').format(date);

class BorrowerDetailRow extends StatelessWidget {
  const BorrowerDetailRow(
    this.label,
    this.value, {
    this.divider = true,
    super.key,
  });

  final String label;
  final String value;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final valueStyle = text.labelLarge?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              );
              final labelText = Text(label, style: text.bodyMedium);
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              if (constraints.maxWidth < 232 * scale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    labelText,
                    const SizedBox(height: 2),
                    Text(value, style: valueStyle),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: labelText),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: valueStyle,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        if (divider) const Divider(height: 1, color: ThemeConfig.ruleLight),
      ],
    );
  }
}
