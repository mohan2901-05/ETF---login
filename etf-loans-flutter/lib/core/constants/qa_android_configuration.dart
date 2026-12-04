import 'package:etf_loans/core/constants/api_constants.dart';
import 'package:etf_loans/core/constants/borrower_features.dart';

const _mockAuth = bool.fromEnvironment('USE_MOCK_AUTH');

// CI checks this evaluated value in the signed debug APK's Flutter bundle.
const qaAndroidBuildConfiguration =
    'ETF_QA_ANDROID:${Constants.baseUrl}'
    '|acceptance=${BorrowerFeatures.loanAcceptance}'
    '|servicing=${BorrowerFeatures.loanServicing}'
    '|payments=${BorrowerFeatures.payments}'
    '|mockAuth=$_mockAuth';
