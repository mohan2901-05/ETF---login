import 'package:etf_loans/core/constants/qa_android_configuration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android QA enables BE-06–08 with the loopback API and real auth', () {
    expect(
      qaAndroidBuildConfiguration,
      'ETF_QA_ANDROID:http://127.0.0.1:8080'
      '|acceptance=true|servicing=true|payments=true|mockAuth=false',
    );
  });
}
