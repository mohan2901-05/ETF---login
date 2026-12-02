import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';

class FaceVerificationInstructions extends StatefulWidget {
  const FaceVerificationInstructions({
    required this.openSession,
    required this.onSessionExpired,
    this.synthetic = false,
    super.key,
  });

  final Future<FaceVerificationSession> Function(bool consent) openSession;
  final VoidCallback onSessionExpired;
  final bool synthetic;

  @override
  State<FaceVerificationInstructions> createState() =>
      _FaceVerificationInstructionsState();
}

class _FaceVerificationInstructionsState
    extends State<FaceVerificationInstructions> {
  bool _consent = false;
  bool _cameraOpen = false;

  Future<void> _start() async {
    if (!_consent || _cameraOpen) return;
    final consent = _consent;
    _cameraOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LiveFaceVerificationScreen(
            openSession: () => widget.openSession(consent),
            onSessionExpired: widget.onSessionExpired,
          ),
        ),
      );
    } finally {
      _cameraOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Face verification',
    description: 'Get ready for the camera check.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const BrandCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.light_mode_outlined),
                title: Text('Sit somewhere well lit.'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.face_outlined),
                title: Text('Remove glasses and hats.'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.center_focus_strong_outlined),
                title: Text('Look straight ahead and follow the prompts.'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            widget.synthetic
                ? 'I agree to use my camera for this synthetic check. The frame stays on this device and is discarded.'
                : 'I agree to use my camera for this identity check.',
          ),
          value: _consent,
          onChanged: (value) => setState(() => _consent = value ?? false),
        ),
        const SizedBox(height: 16),
        PrimaryButton(
          title: 'Start face check',
          enabled: _consent,
          onPressed: _start,
        ),
      ],
    ),
  );
}

enum _CameraState {
  opening,
  ready,
  processing,
  denied,
  unavailable,
  interrupted,
  expired,
  retryLimited,
}

class LiveFaceVerificationScreen extends StatefulWidget {
  const LiveFaceVerificationScreen({
    required this.openSession,
    required this.onSessionExpired,
    super.key,
  });

  final Future<FaceVerificationSession> Function() openSession;
  final VoidCallback onSessionExpired;

  @override
  State<LiveFaceVerificationScreen> createState() =>
      _LiveFaceVerificationState();
}

class _LiveFaceVerificationState extends State<LiveFaceVerificationScreen>
    with WidgetsBindingObserver {
  _CameraState _state = _CameraState.opening;
  FaceVerificationSession? _session;
  FaceVerificationResult? _result;
  String? _captureGuidance;
  int _operation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  void _release() {
    _operation++;
    _session?.close();
    _session = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_result == null &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            (state == AppLifecycleState.inactive && _session != null) ||
            state == AppLifecycleState.detached)) {
      _release();
      setState(() => _state = _CameraState.interrupted);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _release();
    super.dispose();
  }

  Future<void> _open() async {
    _release();
    final operation = _operation;
    setState(() {
      _result = null;
      _captureGuidance = null;
      _state = _CameraState.opening;
    });
    try {
      final session = await widget.openSession();
      if (!mounted || operation != _operation) {
        session.close();
        return;
      }
      setState(() {
        _session = session;
        _state = _CameraState.ready;
      });
    } catch (error) {
      _handleError(error, operation);
    }
  }

  Future<void> _capture() async {
    final session = _session;
    if (session == null || _state != _CameraState.ready) return;
    final operation = _operation;
    setState(() {
      _captureGuidance = null;
      _state = _CameraState.processing;
    });
    try {
      if (session is GuidedFaceSession && !session.readyToCapture) {
        await session.checkPosition();
        if (mounted && operation == _operation)
          setState(() => _state = _CameraState.ready);
        return;
      }
      final result = await session.captureAndVerify();
      if (!mounted || operation != _operation) return;
      _release();
      setState(() => _result = result);
    } catch (error) {
      _handleError(error, operation);
    }
  }

  void _handleError(Object error, int operation) {
    if (!mounted || operation != _operation) return;
    final guidance = switch (error) {
      VerificationIssue.poorCapture =>
        'Move to even light, hold still and try again.',
      VerificationIssue.facePosition => 'Keep one face visible, look straight ahead and follow the position prompt.',
      VerificationIssue.wrongMovement =>
        'Follow the prompted direction and hold that position while you check.',
      VerificationIssue.returnToStart => 'Return to your starting position inside the oval and try capturing again.',
      VerificationIssue.orientationChanged => 'Keep the phone in one orientation and start again with your face centered.',
      _ => null,
    };
    if (guidance != null) {
      setState(() {
        _captureGuidance = guidance;
        _state = _CameraState.ready;
      });
      return;
    }
    _release();
    setState(
      () => _state = switch (error) {
        VerificationIssue.permissionDenied => _CameraState.denied,
        VerificationIssue.expired => _CameraState.expired,
        VerificationIssue.retryLimited => _CameraState.retryLimited,
        VerificationIssue.unavailable ||
        InvalidSessionException() => _CameraState.unavailable,
        _ => _CameraState.interrupted,
      },
    );
    if (error is InvalidSessionException) widget.onSessionExpired();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    if (result != null)
      return FaceVerificationResultScreen(result: result, onRetry: _open);
    final busy =
        _state == _CameraState.opening || _state == _CameraState.processing;
    final session = _session;
    final guided = session is GuidedFaceSession ? session : null;
    final message = switch (_state) {
      _CameraState.opening => 'Starting camera',
      _CameraState.ready =>
        guided?.instruction ?? 'Position your face inside the oval.',
      _CameraState.processing =>
        guided?.readyToCapture == false
            ? 'Checking camera position'
            : guided == null
            ? 'Waiting for the verification provider'
            : 'Processing the capture',
      _CameraState.denied => 'Camera access was denied. Allow access in your device settings, then try again.',
      _CameraState.unavailable =>
        'The camera or verification provider is currently unavailable.',
      _CameraState.interrupted =>
        'The face check was interrupted. You can try again.',
      _CameraState.expired =>
        'This offer expired. Return to Home to check for a current offer.',
      _CameraState.retryLimited =>
        'The retry limit was reached. Try again after 30 minutes.',
    };
    return BorrowerPage(
      title: 'Live face check',
      description:
          guided?.instruction ??
          (_state == _CameraState.ready
              ? message
              : 'Use your front camera for this check.'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_state == _CameraState.ready ||
              (_state == _CameraState.processing && guided != null)) ...[
            _FacePreview(
              textureId: _session?.textureId,
              preview: switch (_session) {
                FacePreviewSession session => session.buildPreview(),
                _ => null,
              },
            ),
            if (guided?.guidedOnly == true) ...[
              const SizedBox(height: 12),
              const BorrowerNotice(
                'Face detection is unavailable here. Follow the guide to complete the demo.',
              ),
            ],
            if (_captureGuidance case final guidance?) ...[
              const SizedBox(height: 12),
              BorrowerNotice(guidance, isError: true),
            ],
          ],
          if (_state != _CameraState.ready)
            BorrowerNotice(
              message,
              isError:
                  _state == _CameraState.denied ||
                  _state == _CameraState.interrupted,
            ),
          if (busy && !MediaQuery.disableAnimationsOf(context)) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 20),
          if (_state == _CameraState.ready)
            PrimaryButton(
              title: guided?.readyToCapture == false
                  ? 'Check position'
                  : 'Capture',
              onPressed: _capture,
            )
          else if (_state == _CameraState.denied ||
              _state == _CameraState.interrupted)
            PrimaryButton(title: 'Try again', onPressed: _open),
        ],
      ),
    );
  }
}

class _FacePreview extends StatelessWidget {
  const _FacePreview({this.textureId, this.preview});

  final int? textureId;
  final Widget? preview;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Camera preview with an oval face guide',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(ThemeConfig.radiusLarge),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (preview case final widget?)
              Center(child: widget)
            else if (textureId case final id?)
              Texture(textureId: id)
            else
              const ColoredBox(color: ThemeConfig.primaryGreenDeep),
            const FractionallySizedBox(
              heightFactor: 0.8,
              widthFactor: 0.48,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: OvalBorder(
                    side: BorderSide(color: ThemeConfig.onDeep, width: 2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class FaceVerificationResultScreen extends StatelessWidget {
  const FaceVerificationResultScreen({
    required this.result,
    required this.onRetry,
    super.key,
  });

  final FaceVerificationResult result;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final message = switch (result.status) {
      VerificationStatus.completed when result.synthetic =>
        'The face check completed for this demo.',
      VerificationStatus.failed when result.synthetic =>
        'The synthetic face check failed.',
      VerificationStatus.completed =>
        'The verification provider confirmed your face check.',
      VerificationStatus.failed =>
        'The verification provider could not verify your face check.',
      VerificationStatus.pending =>
        'The verification provider is still reviewing your check.',
      VerificationStatus.unavailable =>
        'The verification provider could not return a result.',
    };
    return BorrowerPage(
      title: 'Face verification result',
      description: message,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BorrowerNotice(
            result.status.label,
            isError: result.status == VerificationStatus.failed,
          ),
          const SizedBox(height: 20),
          if (result.canRetry &&
              result.status == VerificationStatus.failed) ...[
            PrimaryButton(title: 'Try again', onPressed: onRetry),
            const SizedBox(height: 12),
          ],
          OutlineButton(
            title: 'Back to instructions',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
