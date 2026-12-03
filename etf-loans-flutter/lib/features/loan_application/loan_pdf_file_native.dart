import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('etf_loans/loan_pdf');

Future<void> showLoanPdf(
  BuildContext context,
  Uint8List bytes,
  String filename, {
  required bool save,
}) => _channel.invokeMethod<void>(save ? 'save' : 'open', {
  'bytes': bytes,
  'filename': filename,
});
