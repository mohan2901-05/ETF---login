import 'package:flutter/material.dart';
import 'package:etf_loans/core/constants/app_routes.dart';
import 'package:etf_loans/core/constants/borrower_features.dart';
import 'package:etf_loans/features/authentication/services/authentication_service.dart';
import 'package:etf_loans/features/authentication/services/borrower_session.dart';
import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:etf_loans/features/authentication/models/auth_models.dart';
import 'package:etf_loans/features/authentication/screens/borrower_account_tabs.dart';
import 'package:etf_loans/features/authentication/screens/borrower_dashboard.dart';
import 'package:etf_loans/features/authentication/screens/borrower_inbox.dart';
import 'package:etf_loans/features/authentication/screens/borrower_payment_pages.dart';
import 'package:etf_loans/features/authentication/services/api_borrower_payments.dart';
import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/eligibility/api_eligibility_service.dart';
import 'package:etf_loans/features/eligibility/eligibility_flow.dart';
import 'package:etf_loans/features/eligibility/eligibility_models.dart';
import 'package:etf_loans/features/eligibility/eligibility_service.dart';
import 'package:etf_loans/features/loan_application/api_loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_confirmation_screen.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_selection_screen.dart';
import 'package:etf_loans/features/loan_application/loan_servicing.dart';
import 'package:etf_loans/features/onboarding/api_borrower_service.dart';
import 'package:etf_loans/features/onboarding/borrower_details.dart';
import 'package:etf_loans/features/onboarding/borrower_flow.dart';
import 'package:etf_loans/features/onboarding/borrower_service.dart';
import 'package:etf_loans/features/verification/additional_verification_service.dart';
import 'package:etf_loans/features/verification/additional_verification_models.dart';
import 'package:etf_loans/features/verification/api_verification_service.dart';
import 'package:etf_loans/features/verification/verification_checklist_screen.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';

class HomeScreen extends StatefulWidget {
  final UserProfile? initialUser;
  final String? initialToken;
  final AuthenticationService? authenticationService;
  final BorrowerService? borrowerService;
  final EligibilityService? eligibilityService;
  final LoanQuoteService? loanQuoteService;
  final LoanAcceptanceService? loanAcceptanceService;
  final LoanServicingService? loanServicingService;
  final LoanVerificationService? verificationService;
  final AdditionalVerificationService? additionalVerificationService;
  final Future<EligibilityAssessment?> Function(String token)?
  loadCurrentEligibility;

  const HomeScreen({
    this.initialUser,
    this.initialToken,
    this.authenticationService,
    this.borrowerService,
    this.eligibilityService,
    this.loanQuoteService,
    this.loanAcceptanceService,
    this.loanServicingService,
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
  late final ApiBorrowerPayments _payments;
  late final ApiVerificationService _apiVerificationService;

  UserProfile? _user;
  String? _accessToken;
  bool _isLoading = true;
  bool _isSigningOut = false;
  bool _openingBorrowerFlow = false;
  bool _loanSelectionOpen = false;
  bool _servicingRouteOpen = false;
  BorrowerTab _tab = BorrowerTab.home;
  Future<LoanApplication?>? _latestApplication;
  ServicingOverview? _servicing;
  ServicedLoan? _repayment;
  String? _repaymentError;
  bool _servicingLoading = false;
  String? _servicingError;
  bool get _servicingFailed => _servicingError != null;
  LoanServicingService? get _servicingService =>
      widget.loanServicingService ??
      (BorrowerFeatures.loanServicing ? _apiLoanQuoteService : null);
  String? _errorMessage;
  BorrowerProfile? _profile;
  EligibilityAssessment? _assessment;
  bool _dashboardLoading = false;
  String? _dashboardError;
  bool get _dashboardFailed => _dashboardError != null;
  bool _verificationOpen = false;
  bool _verificationLoadFailed = false;
  Map<VerificationKind, VerificationCheck>? _checks;
  AddressDetails? _address;
  LoanVerificationService get _verification =>
      widget.verificationService ?? _apiVerificationService;
  AdditionalVerificationService get _additionalVerification =>
      widget.additionalVerificationService ?? _apiVerificationService;

  @override
  void initState() {
    super.initState();
    final network = NetworkService();
    _authService =
        widget.authenticationService ??
        AuthenticationService(networkService: network);
    _apiBorrowerService = ApiBorrowerService(network);
    _apiEligibilityService = ApiEligibilityService(network);
    _apiLoanQuoteService = ApiLoanQuoteService(network);
    _payments = ApiBorrowerPayments(network);
    _apiVerificationService = ApiVerificationService(network);
    _initializeUser();
  }

  Future<void> _initializeUser() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      _accessToken = widget.initialToken ?? await BorrowerSession.read();
      if (!mounted) return;

      if (widget.initialUser != null && widget.initialToken != null) {
        _user = widget.initialUser;
      } else if (_accessToken != null) {
        _user = await _authService.getUserProfile(accessToken: _accessToken!);
      }
    } on InvalidSessionException {
      final token = _accessToken;
      if (mounted && token != null) await _expireBorrowerSession(token);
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
    final servicing = _loadServicing();
    setState(() {
      _dashboardLoading = true;
      _dashboardError = null;
      _verificationLoadFailed = false;
      _assessment = null;
      _checks = null;
      _address = null;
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
            final checks = await _verification.loadChecklist(
              accessToken: token,
              offerReference: offer,
            );
            if (!mounted || _accessToken != token) return;
            _checks = checks;
            final savedAddress = _additionalVerification;
            if (checks[VerificationKind.address]?.status ==
                    VerificationStatus.completed &&
                savedAddress is SavedVerificationAddress) {
              _address = await (savedAddress as SavedVerificationAddress)
                  .loadAddress(accessToken: token, offerReference: offer);
            }
          } on InvalidSessionException {
            rethrow;
          } catch (_) {
            _verificationLoadFailed = true;
          }
        }
      }
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
    } catch (error) {
      _dashboardError = error is AppError
          ? error.message
          : 'Eligibility could not be loaded';
    } finally {
      if (mounted) setState(() => _dashboardLoading = false);
      await servicing;
    }
  }

  Future<void> _loadServicing() async {
    final token = _accessToken;
    final service = _servicingService;
    if (token == null || service == null || _servicingLoading) return;
    setState(() {
      _servicingLoading = true;
      _servicingError = null;
      _repaymentError = null;
    });
    try {
      final overview = await service.loadServicing(token);
      if (!mounted || _accessToken != token) return;
      setState(() {
        _servicing = overview;
        _repayment = null;
      });
      final id = overview.currentActivity?.loanId;
      if (BorrowerFeatures.payments && id != null) {
        try {
          final loan = await service.loadLoan(token, id);
          if (mounted && _accessToken == token) {
            setState(() => _repayment = loan);
          }
        } on InvalidSessionException {
          rethrow;
        } catch (error) {
          if (mounted && _accessToken == token) {
            setState(
              () => _repaymentError = error is AppError
                  ? error.message
                  : 'Could not load your next EMI.',
            );
          }
        }
      }
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
    } catch (error) {
      if (mounted && _accessToken == token) {
        setState(
          () => _servicingError = error is AppError
              ? error.message
              : 'Could not load your loan balances.',
        );
      }
    } finally {
      if (mounted && _accessToken == token)
        setState(() => _servicingLoading = false);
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

  void _selectTab(BorrowerTab tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      if (tab == BorrowerTab.loans && _servicingService == null)
        _latestApplication = _loadLatestApplication();
    });
    if (tab != BorrowerTab.profile) _loadServicing();
  }

  Future<void> _openServicedLoan(String id) async {
    final token = _accessToken;
    final service = _servicingService;
    if (token == null || service == null) return;
    await _openServicingRoute(
      MaterialPageRoute(
        builder: (_) => BorrowerLoanDetail(
          onPay: !BorrowerFeatures.payments
              ? null
              : (loan) => _openPayment(token, id, loan.payableInstallment!),
          onPaymentResult: !BorrowerFeatures.payments
              ? null
              : (paymentId) => _openPaymentStatus(token, id, paymentId),
          load: () => _accountCall(token, () => service.loadLoan(token, id)),
        ),
      ),
    );
  }

  Future<void> _openServicingRoute(Route<void> route) async {
    if (_servicingRouteOpen) return;
    _servicingRouteOpen = true;
    try {
      await Navigator.of(context).push(route);
      if (mounted) await _loadServicing();
    } finally {
      _servicingRouteOpen = false;
    }
  }

  Route<void> _paymentRoute(
    String token,
    String loanId,
    LoanInstallment installment, {
    bool fromHome = false,
  }) => MaterialPageRoute(
    builder: (_) => BorrowerPaymentPage(
      installment: installment,
      start: (key, scenario) => _accountCall(
        token,
        () => _payments.start(token, loanId, installment.number, key, scenario),
      ),
      read: (id) => _readPayment(token, loanId, id),
      returnLabel: fromHome ? 'Back to Home' : 'Back to repayment schedule',
    ),
  );

  Route<void> _paymentStatusRoute(
    String token,
    String loanId,
    String paymentId, {
    bool fromHome = false,
  }) => MaterialPageRoute(
    builder: (_) => BorrowerPaymentResult(
      load: () => _readPayment(token, loanId, paymentId),
      returnLabel: fromHome ? 'Back to Home' : 'Back to repayment schedule',
    ),
  );

  Future<SyntheticPayment> _readPayment(
    String token,
    String loanId,
    String id,
  ) => _accountCall(token, () => _payments.payment(token, loanId, id));

  Future<void> _openPayment(
    String token,
    String loanId,
    LoanInstallment installment,
  ) async {
    await Navigator.of(context).push(_paymentRoute(token, loanId, installment));
    if (mounted) await _loadServicing();
  }

  Future<void> _openPaymentStatus(
    String token,
    String loanId,
    String paymentId,
  ) async {
    await Navigator.of(context)
        .push(_paymentStatusRoute(token, loanId, paymentId));
    if (mounted) await _loadServicing();
  }

  Future<T> _accountCall<T>(String token, Future<T> Function() call) async {
    try {
      return await call();
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
      rethrow;
    }
  }

  void _openNotifications(String token) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (routeContext) => BorrowerInbox(
        load: () => _accountCall(token, () => _payments.notifications(token)),
        markRead: (id) =>
            _accountCall(token, () => _payments.markRead(token, id)),
        navigation: MediaQuery.sizeOf(routeContext).width >= 900
            ? null
            : SafeArea(
                top: false,
                child: BorrowerTabBar(
                  selected: BorrowerTab.home,
                  desktop: false,
                  onSelect: (tab) {
                    Navigator.pop(routeContext);
                    _selectTab(tab);
                  },
                ),
              ),
      ),
    ),
  );

  void _openDeletion(String token) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => BorrowerDeletionPage(
        load: () => _accountCall(token, () => _payments.activeDeletion(token)),
        request: (key, text) => _accountCall(
          token,
          () => _payments.requestDeletion(token, key, text),
        ),
        cancel: (id) =>
            _accountCall(token, () => _payments.cancelDeletion(token, id)),
      ),
    ),
  );

  Future<LoanApplication?>? _loadLatestApplication() {
    final token = _accessToken;
    final service =
        widget.loanAcceptanceService ??
        (BorrowerFeatures.loanAcceptance ? _apiLoanQuoteService : null);
    if (token == null || service == null) return null;
    return _readLatestApplication(service, token);
  }

  Future<LoanApplication?> _readLatestApplication(
    LoanAcceptanceService service,
    String token,
  ) async {
    try {
      return await service.latest(token);
    } on InvalidSessionException {
      if (mounted) await _expireBorrowerSession(token);
      return null;
    }
  }

  void _openApplication(LoanApplication application) {
    final navigator = Navigator.of(context);
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => LoanConfirmationScreen(
          application: application,
          onBack: navigator.pop,
        ),
      ),
    );
  }

  Future<void> _logout() async {
    if (_isSigningOut) return;
    setState(() => _isSigningOut = true);
    try {
      final token = _accessToken;
      if (token != null && token.isNotEmpty) {
        await _authService.logout(accessToken: token);
      }
      if (token != null) await BorrowerSession.clearIfCurrent(token);
      if (mounted) _returnToSignIn();
    } on InvalidSessionException {
      final token = _accessToken;
      if (mounted && token != null) await _expireBorrowerSession(token);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is AppError
                  ? error.message
                  : 'Sign-out failed. Please try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  void _returnToSignIn() {
    Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.signIn, (_) => false);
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
        (_servicingService != null &&
            (_servicing?.hasExposure != false ||
                _servicingFailed ||
                _servicingLoading)) ||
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
            acceptanceService: BorrowerFeatures.loanAcceptance
                ? _apiLoanQuoteService
                : null,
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
      await BorrowerSession.clearIfCurrent(token);
    } catch (_) {
      // A storage failure does not make an expired session usable.
    }
    if (mounted) {
      final messenger = ScaffoldMessenger.of(context);
      _returnToSignIn();
      messenger.showSnackBar(
        SnackBar(content: Text(InvalidSessionException().message)),
      );
    }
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
    final displayName = name == null || name.trim().isEmpty
        ? 'Borrower'
        : name.trim();
    final openVerification = canNavigate && offer != null
        ? () => _resumeVerification(token, offer)
        : null;
    final activity = _servicing?.dashboardActivity;
    final loanId = activity?.loanId;
    final pending = _repayment?.pendingPaymentId;
    final payable = _repayment?.payableInstallment;
    final canPay =
        BorrowerFeatures.payments &&
        canNavigate &&
        !_servicingLoading &&
        !_servicingFailed &&
        loanId != null;
    final page = switch (_tab) {
      BorrowerTab.loans => BorrowerLoansTab(
        application: _latestApplication,
        history: _servicing?.history,
        refreshing: _servicingLoading && _servicing == null,
        failed: _servicingFailed,
        onRetry: _servicingService != null
            ? _loadServicing
            : () {
                final latest = _loadLatestApplication();
                setState(() {
                  _latestApplication = latest;
                });
              },
        onLimit: () => _selectTab(BorrowerTab.home),
        onOpen: _openApplication,
        onLoan: _openServicedLoan,
      ),
      BorrowerTab.profile => BorrowerProfileTab(
        name: displayName,
        mobile: _user!.mobileNumber,
        profile: _profile,
        checks: _checks,
        address: _address,
        loading: _dashboardLoading && _profile == null,
        failed: _dashboardFailed && _profile == null,
        onRetry: _loadDashboard,
        onUpdate: canNavigate
            ? () => _openBorrowerFlow(update: _profile != null)
            : null,
        onVerification: openVerification,
        onSignOut: enabled ? _logout : null,
        onDeleteAccount: BorrowerFeatures.payments && enabled && token != null
            ? () => _openDeletion(token)
            : null,
      ),
      BorrowerTab.home => BorrowerDashboard(
        name: displayName,
        loading: _dashboardLoading && assessment == null,
        loadFailed: _dashboardFailed,
        loadError: _dashboardError,
        hasProfile: _profile != null,
        assessment: assessment,
        onRetry: _loadDashboard,
        onDetails: canNavigate ? () => _openBorrowerFlow(update: false) : null,
        onProfile: canNavigate ? () => _openBorrowerFlow(update: true) : null,
        onRepayments: () => _selectTab(BorrowerTab.loans),
        onNotifications: BorrowerFeatures.payments && enabled && token != null
            ? () => _openNotifications(token)
            : null,
        servicing: _servicingFailed ? null : _servicing,
        servicingLoading: _servicingLoading,
        servicingFailed: _servicingFailed,
        onRetryServicing: _loadServicing,
        servicingError: _servicingError,
        repayment: _repayment,
        repaymentError: _repaymentError,
        onViewActivity:
            !canNavigate ||
                _servicingLoading ||
                _servicingFailed ||
                activity == null
            ? null
            : loanId != null
            ? () => _openServicedLoan(loanId)
            : () => _openApplication(activity.application),
        onPay: canPay && payable != null
            ? () => _openServicingRoute(
                _paymentRoute(token, loanId, payable, fromHome: true),
              )
            : null,
        onPaymentStatus: canPay && pending != null
            ? () => _openServicingRoute(
                _paymentStatusRoute(token, loanId, pending, fromHome: true),
              )
            : null,
        onLoan:
            canNavigate &&
                offer != null &&
                (_servicingService == null ||
                    (_servicing?.hasExposure == false &&
                        !_servicingLoading &&
                        !_servicingFailed))
            ? () => _resumeLoan(token, assessment!)
            : null,
        verification: offer == null
            ? null
            : DashboardVerification(
                checks: _checks,
                failed: _verificationLoadFailed,
                onOpen: openVerification,
              ),
      ),
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 900;
        final tabs = BorrowerTabBar(
          selected: _tab,
          onSelect: _selectTab,
          desktop: desktop,
        );
        return Column(
          children: [
            if (desktop) tabs,
            Expanded(child: page),
            if (!desktop) tabs,
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    if (widget.authenticationService == null) _authService.close();
    super.dispose();
  }
}
