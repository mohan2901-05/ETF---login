import 'package:flutter/material.dart';
import 'package:etf_loans/core/constants/app_routes.dart';
import 'package:etf_loans/features/authentication/services/authentication_service.dart';
import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:etf_loans/features/authentication/models/auth_models.dart';
import 'package:etf_loans/features/authentication/screens/borrower_dashboard.dart';
import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/eligibility/api_eligibility_service.dart';
import 'package:etf_loans/features/eligibility/eligibility_flow.dart';
import 'package:etf_loans/features/eligibility/eligibility_models.dart';
import 'package:etf_loans/features/eligibility/eligibility_service.dart';
import 'package:etf_loans/features/loan_application/api_loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_confirmation_screen.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_selection_screen.dart';
import 'package:etf_loans/features/onboarding/api_borrower_service.dart';
import 'package:etf_loans/features/onboarding/borrower_details.dart';
import 'package:etf_loans/features/onboarding/borrower_flow.dart';
import 'package:etf_loans/features/onboarding/borrower_service.dart';
import 'package:etf_loans/features/verification/additional_verification_service.dart';
import 'package:etf_loans/features/verification/api_verification_service.dart';
import 'package:etf_loans/features/verification/verification_checklist_screen.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class HomeScreen extends StatefulWidget {
  final UserProfile? initialUser;
  final String? initialToken;
  final BorrowerService? borrowerService;
  final EligibilityService? eligibilityService;
  final LoanQuoteService? loanQuoteService;
  final LoanVerificationService? verificationService;
  final AdditionalVerificationService? additionalVerificationService;
  final Future<EligibilityAssessment?> Function(String token)?
  loadCurrentEligibility;

  const HomeScreen({
    this.initialUser,
    this.initialToken,
    this.borrowerService,
    this.eligibilityService,
    this.loanQuoteService,
    this.verificationService,
    this.additionalVerificationService,
    this.loadCurrentEligibility,
    super.key,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final AuthenticationService _authService;
  late final BorrowerService _apiBorrowerService;
  late final ApiEligibilityService _apiEligibilityService;
  late final ApiLoanQuoteService _apiLoanQuoteService;
  static const _acceptanceEnabled = bool.fromEnvironment(
    'SYNTHETIC_LOAN_ACCEPTANCE',
  );
  late final ApiVerificationService _apiVerificationService;
  late final FlutterSecureStorage _secureStorage;

  UserProfile? _user;
  String? _accessToken;
  bool _isLoading = true;
  bool _isSigningOut = false;
  bool _openingBorrowerFlow = false;
  bool _loanSelectionOpen = false;
  bool _applicationOpening = false;
  String? _errorMessage;
  BorrowerProfile? _profile;
  EligibilityAssessment? _assessment;
  bool _dashboardLoading = false;
  bool _dashboardFailed = false;
  bool _verificationOpen = false;
  bool _verificationLoadFailed = false;
  Map<VerificationKind, VerificationCheck>? _checks;
  LoanVerificationService get _verification =>
      widget.verificationService ?? _apiVerificationService;
  AdditionalVerificationService get _additionalVerification =>
      widget.additionalVerificationService ?? _apiVerificationService;

  @override
  void initState() {
    super.initState();
    final network = NetworkService();
    _authService = AuthenticationService(networkService: network);
    _apiBorrowerService = ApiBorrowerService(network);
    _apiEligibilityService = ApiEligibilityService(network);
    _apiLoanQuoteService = ApiLoanQuoteService(network);
    _apiVerificationService = ApiVerificationService(network);
    _secureStorage = const FlutterSecureStorage();
    _initializeUser();
  }

  Future<void> _initializeUser() async {
    _errorMessage = null;
    try {
      _accessToken =
          widget.initialToken ?? await _secureStorage.read(key: 'accessToken');

      if (widget.initialUser != null && widget.initialToken != null) {
        _user = widget.initialUser;
      } else if (_accessToken != null) {
        _user = await _authService.getUserProfile(accessToken: _accessToken!);
      }
    } on InvalidSessionException {
      await _secureStorage.delete(key: 'accessToken');
      if (mounted) _returnToSignIn();
    } on AppError catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = 'Failed to load user profile';
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
    if (mounted && _user != null) await _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    final token = _accessToken;
    if (token == null || _dashboardLoading) return;
    setState(() {
      _dashboardLoading = true;
      _dashboardFailed = false;
      _verificationLoadFailed = false;
      _assessment = null;
      _checks = null;
    });
    try {
      final profile = await (widget.borrowerService ?? _apiBorrowerService)
          .loadProfile(accessToken: token);
      if (!mounted || _accessToken != token) return;
      _profile = profile;
      final loadCurrent =
          widget.loadCurrentEligibility ??
          (widget.eligibilityService == null
              ? _apiEligibilityService.loadCurrent
              : null);
      if (profile != null && loadCurrent != null) {
        final assessment = await loadCurrent(token);
        if (!mounted || _accessToken != token) return;
        _assessment = assessment;
        final offer = assessment?.offer?.applicationReference;
        if (offer != null) {
          setState(() {});
          try {
            _checks = await _verification.loadChecklist(
              accessToken: token,
              offerReference: offer,
            );
          } on InvalidSessionException {
            rethrow;
          } catch (_) {
            _verificationLoadFailed = true;
          }
        }
      }
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
    } catch (_) {
      _dashboardFailed = true;
    } finally {
      if (mounted) setState(() => _dashboardLoading = false);
    }
  }

  Future<void> _resumeVerification(String token, String offer) async {
    if (_verificationOpen) return;
    setState(() => _verificationOpen = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => VerificationChecklistScreen(
            accessToken: token,
            offerReference: offer,
            service: _verification,
            additionalService: _additionalVerification,
            returnLabel: 'Return to home',
            onSessionExpired: () => _expireBorrowerSession(token),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _verificationOpen = false);
        await _loadDashboard();
      }
    }
  }

  Future<void> _resumeLoan(
    String token,
    EligibilityAssessment assessment,
  ) async {
    if (_openingBorrowerFlow || _loanSelectionOpen) return;
    setState(() => _openingBorrowerFlow = true);
    try {
      await (widget.eligibilityService ?? _apiEligibilityService).confirmOffer(
        accessToken: token,
        assessment: assessment,
      );
      if (mounted) await _openLoanSelection(token, assessment);
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not resume this offer.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _openingBorrowerFlow = false);
        await _loadDashboard();
      }
    }
  }

  Future<void> _openApplication(String token) async {
    if (_applicationOpening) return;
    setState(() => _applicationOpening = true);
    try {
      final application = await _apiLoanQuoteService.latest(token);
      if (!mounted || _accessToken != token) return;
      if (application == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You have no submitted application.')),
        );
        return;
      }
      final navigator = Navigator.of(context);
      await navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => LoanConfirmationScreen(
            application: application,
            onBack: navigator.pop,
          ),
        ),
      );
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
    } catch (_) {
      if (mounted && _accessToken == token) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not load your submitted application.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _applicationOpening = false);
    }
  }

  Future<void> _logout() async {
    if (_isSigningOut) return;
    setState(() => _isSigningOut = true);
    try {
      final token = _accessToken;
      if (token != null && token.isNotEmpty) {
        await _authService.logout(accessToken: token);
      }
      await _secureStorage.delete(key: 'accessToken');
      if (mounted) _returnToSignIn();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sign-out failed. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  void _returnToSignIn() {
    final navigator = Navigator.of(context);
    var foundSignIn = false;
    navigator.popUntil((route) {
      foundSignIn = route.settings.name == AppRoutes.signIn;
      return foundSignIn || route.isFirst;
    });
    if (!foundSignIn) navigator.pushNamed(AppRoutes.signIn);
  }

  Future<void> _openBorrowerFlow({required bool update}) async {
    final token = _accessToken;
    final user = _user;
    if (_openingBorrowerFlow ||
        _isSigningOut ||
        user == null ||
        token == null ||
        token.isEmpty) {
      return;
    }

    setState(() => _openingBorrowerFlow = true);
    var refreshDashboard = false;
    try {
      final result = await _pushBorrowerDetails(
        update: update,
        token: token,
        accountName: user.name,
      );
      if (!mounted || result == null) return;
      if (result == BorrowerFlowResult.sessionExpired) {
        await _expireBorrowerSession(token);
        return;
      }
      refreshDashboard = true;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/checking'),
          builder: (_) => EligibilityFlow(
            accessToken: token,
            borrowerName: user.name,
            initialKind: result == BorrowerFlowResult.checkEligibility
                ? EligibilityCheckKind.initial
                : EligibilityCheckKind.recheck,
            service: widget.eligibilityService ?? _apiEligibilityService,
            openUpdateDetails: () => _pushBorrowerDetails(
              update: true,
              token: token,
              accountName: user.name,
            ),
            onSessionExpired: () => _expireBorrowerSession(token),
            onLoanApplicationRequested: (assessment) =>
                _openLoanSelection(token, assessment),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _openingBorrowerFlow = false);
        if (refreshDashboard) await _loadDashboard();
      }
    }
  }

  Future<BorrowerFlowResult?> _pushBorrowerDetails({
    required bool update,
    required String token,
    required String? accountName,
  }) {
    return Navigator.of(context).push<BorrowerFlowResult>(
      MaterialPageRoute(
        settings: RouteSettings(name: update ? '/update' : '/details'),
        builder: (_) => BorrowerFlow(
          accessToken: token,
          openUpdate: update,
          accountName: accountName,
          service: widget.borrowerService ?? _apiBorrowerService,
        ),
      ),
    );
  }

  Future<bool> _openLoanSelection(
    String token,
    EligibilityAssessment assessment,
  ) async {
    final reference = assessment.offer?.applicationReference;
    if (_loanSelectionOpen ||
        _accessToken != token ||
        reference == null ||
        reference.trim().isEmpty) {
      return false;
    }
    _loanSelectionOpen = true;
    try {
      final exit = await Navigator.of(context).push<LoanSelectionExit>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/offer'),
          builder: (_) => LoanSelectionScreen(
            accessToken: token,
            offerReference: reference,
            syntheticOffer: assessment.synthetic,
            service: widget.loanQuoteService ?? _apiLoanQuoteService,
            acceptanceService: _acceptanceEnabled ? _apiLoanQuoteService : null,
            verificationService: _verification,
            additionalVerificationService: _additionalVerification,
            revalidateOffer: () =>
                (widget.eligibilityService ?? _apiEligibilityService)
                    .confirmOffer(accessToken: token, assessment: assessment),
            onSessionExpired: () => _expireBorrowerSession(token),
          ),
        ),
      );
      return exit == LoanSelectionExit.staleOffer;
    } finally {
      _loanSelectionOpen = false;
    }
  }

  Future<void> _expireBorrowerSession(String token) async {
    if (_accessToken != token) return;
    setState(() {
      _accessToken = null;
      _user = null;
    });
    try {
      if (await _secureStorage.read(key: 'accessToken') == token) {
        await _secureStorage.delete(key: 'accessToken');
      }
    } catch (_) {
      // A storage failure does not make an expired session usable.
    }
    if (mounted) _returnToSignIn();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeConfig.paperBg,
      body: SafeArea(
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  color: ThemeConfig.primaryGreen,
                ),
              )
            : _errorMessage != null
            ? _buildErrorView()
            : _user == null
            ? const Center(child: Text('No user data'))
            : _buildContent(),
      ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: ThemeConfig.errorRed),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              style: TextStyle(
                fontFamily: ThemeConfig.bodyFontFamily,
                fontSize: 16,
                color: ThemeConfig.errorRed,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _initializeUser,
              style: ElevatedButton.styleFrom(
                backgroundColor: ThemeConfig.primaryGreen,
                foregroundColor: ThemeConfig.onDeep,
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    final enabled =
        !_isSigningOut && !_openingBorrowerFlow && !_verificationOpen;
    final token = _accessToken;
    final canNavigate = enabled && token != null && token.isNotEmpty;
    final assessment = _assessment;
    final offer = assessment?.offer?.applicationReference;
    final name = _profile?.details.fullName ?? _user?.name;
    return BorrowerDashboard(
      name: name == null || name.trim().isEmpty ? 'Borrower' : name.trim(),
      loading: _dashboardLoading && assessment == null,
      loadFailed: _dashboardFailed,
      hasProfile: _profile != null,
      assessment: assessment,
      onRetry: _loadDashboard,
      onDetails: canNavigate ? () => _openBorrowerFlow(update: false) : null,
      onProfile: canNavigate ? () => _openBorrowerFlow(update: true) : null,
      onSignOut: enabled ? _logout : null,
      onLoan: canNavigate && offer != null
          ? () => _resumeLoan(token, assessment!)
          : null,
      onApplication: _acceptanceEnabled && canNavigate && !_applicationOpening
          ? () => _openApplication(token)
          : null,
      verification: offer == null
          ? null
          : DashboardVerification(
              checks: _checks,
              failed: _verificationLoadFailed,
              onOpen: canNavigate
                  ? () => _resumeVerification(token, offer)
                  : null,
            ),
    );
  }

  @override
  void dispose() {
    _authService.close();
    super.dispose();
  }
}
