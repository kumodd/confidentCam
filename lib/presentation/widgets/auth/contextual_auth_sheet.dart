import 'dart:async';

import 'package:country_code_picker/country_code_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pinput/pinput.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/datasources/local/hive_auth_datasource.dart';
import '../../../domain/entities/user.dart';
import '../../../domain/repositories/user_repository.dart';
import '../../../services/auth_gate_service.dart';
import '../../bloc/auth/auth_bloc.dart';
import '../../bloc/auth/auth_event.dart';
import '../../bloc/auth/auth_state.dart';

enum _AuthSheetStep { entry, otp, name }

/// Modal contextual authentication bottom sheet that runs entirely inline
/// (Entry -> OTP -> Optional First Name) so the underlying route and any
/// unsaved form inputs remain mounted and intact.
///
/// Honors all dynamic `app_config` flags (`enable_email_auth`, `enable_phone_auth`,
/// `enable_google_auth`, `otp_length`, `otp_resend_delay_seconds`,
/// `max_otp_attempts`, `otp_lockout_minutes`).
class ContextualAuthBottomSheet extends StatefulWidget {
  final AuthPromptSpec spec;

  const ContextualAuthBottomSheet({
    super.key,
    required this.spec,
  });

  /// Opens the contextual sheet and returns the authenticated [User], or `null`
  /// if dismissed/cancelled.
  static Future<User?> show(
    BuildContext context, {
    required AuthPromptSpec spec,
  }) {
    final authBloc = context.read<AuthBloc>();
    return showModalBottomSheet<User?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => BlocProvider.value(
        value: authBloc,
        child: ContextualAuthBottomSheet(spec: spec),
      ),
    );
  }

  @override
  State<ContextualAuthBottomSheet> createState() =>
      _ContextualAuthBottomSheetState();
}

class _ContextualAuthBottomSheetState extends State<ContextualAuthBottomSheet>
    with TickerProviderStateMixin {
  late TabController _tabController;
  RemoteConfigService? _remoteConfig;
  int _tabCount = 1;

  _AuthSheetStep _step = _AuthSheetStep.entry;

  // Step 1: Entry
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneFormKey = GlobalKey<FormState>();
  final _emailFormKey = GlobalKey<FormState>();
  String _countryCode = '+91';

  // Step 2: OTP
  final _otpController = TextEditingController();
  final _otpFocusNode = FocusNode();
  String _sentTarget = '';
  bool _sentIsEmail = false;
  int _resendTimer = 0;
  Timer? _resendCountdownTimer;
  Timer? _lockoutCountdownTimer;
  int _attemptCount = 0;
  bool _isLocked = false;
  int _lockoutTimer = 0;
  bool _awaitingVerification = false;

  // Step 3: Optional name for brand-new users
  final _nameController = TextEditingController();
  User? _authenticatedUser;
  bool _savingName = false;

  String? _inlineError;
  bool _isBusy = false;

  late final TapGestureRecognizer _termsTapRecognizer;
  late final TapGestureRecognizer _privacyTapRecognizer;

  bool get _enablePhoneAuth =>
      _remoteConfig?.enablePhoneAuth ?? AppConfig.enablePhoneAuth;
  bool get _enableEmailAuth =>
      _remoteConfig?.enableEmailAuth ?? AppConfig.enableEmailAuth;
  bool get _enableGoogleAuth => _remoteConfig?.enableGoogleAuth ?? false;
  bool get _hasPrimaryTabAuth => _enablePhoneAuth || _enableEmailAuth;

  int get _otpLength => _remoteConfig?.otpLength ?? AppConfig.otpLength;
  int get _resendDelaySeconds =>
      _remoteConfig?.otpResendDelaySeconds ?? AppConfig.otpResendDelaySeconds;
  int get _maxOtpAttempts =>
      _remoteConfig?.maxOtpAttempts ?? AppConfig.maxOtpAttempts;
  int get _otpLockoutMinutes =>
      _remoteConfig?.otpLockoutMinutes ?? AppConfig.otpLockoutMinutes;

  HiveAuthDataSource? get _localAuth =>
      sl.isRegistered<HiveAuthDataSource>() ? sl<HiveAuthDataSource>() : null;

  @override
  void initState() {
    super.initState();
    if (sl.isRegistered<RemoteConfigService>()) {
      _remoteConfig = sl<RemoteConfigService>();
      _remoteConfig!.addListener(_onRemoteConfigChanged);
      _remoteConfig!.refresh();
    }
    _tabCount = _getEnabledTabCount();
    _tabController = TabController(length: _tabCount, vsync: this);
    _termsTapRecognizer = TapGestureRecognizer()
      ..onTap = () => _openUrl('https://confidentcreator.app/terms-of-service.html');
    _privacyTapRecognizer = TapGestureRecognizer()
      ..onTap = () => _openUrl('https://confidentcreator.app/privacy-policy.html');
  }

  void _onRemoteConfigChanged() {
    if (!mounted) return;
    final nextCount = _getEnabledTabCount();
    if (nextCount != _tabCount) {
      final old = _tabController;
      _tabCount = nextCount;
      _tabController = TabController(length: _tabCount, vsync: this);
      old.dispose();
    }
    setState(() {});
  }

  int _getEnabledTabCount() {
    int count = 0;
    if (_enablePhoneAuth) count++;
    if (_enableEmailAuth) count++;
    return count > 0 ? count : 1;
  }

  @override
  void dispose() {
    _remoteConfig?.removeListener(_onRemoteConfigChanged);
    _resendCountdownTimer?.cancel();
    _lockoutCountdownTimer?.cancel();
    _tabController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _otpController.dispose();
    _otpFocusNode.dispose();
    _nameController.dispose();
    _termsTapRecognizer.dispose();
    _privacyTapRecognizer.dispose();
    super.dispose();
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _submitPhone() {
    if (!(_phoneFormKey.currentState?.validate() ?? false)) return;
    setState(() => _inlineError = null);
    final rawPhone = _phoneController.text.trim();
    final localNumber =
        rawPhone.startsWith('0') ? rawPhone.substring(1) : rawPhone;
    final phone = '$_countryCode$localNumber';
    context.read<AuthBloc>().add(PhoneSubmitted(phone));
  }

  void _submitEmail() {
    if (!(_emailFormKey.currentState?.validate() ?? false)) return;
    setState(() => _inlineError = null);
    final email = _emailController.text.trim();
    context.read<AuthBloc>().add(EmailOtpRequested(email));
  }

  void _enterOtpStep(String target, bool isEmail) {
    _sentTarget = target;
    _sentIsEmail = isEmail;
    _otpController.clear();
    _awaitingVerification = false;
    _inlineError = null;
    _restoreLockoutFor(target);
    _startResendTimer();
    setState(() {
      _step = _AuthSheetStep.otp;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isLocked) {
        _otpFocusNode.requestFocus();
      }
    });
  }

  void _restoreLockoutFor(String target) {
    _attemptCount = 0;
    _isLocked = false;
    _lockoutTimer = 0;
    _lockoutCountdownTimer?.cancel();

    final localAuth = _localAuth;
    if (localAuth == null) return;
    _attemptCount = localAuth.getOtpAttempts(target);
    final lockoutUntil = localAuth.getOtpLockoutUntil(target);
    if (lockoutUntil != null) {
      final remaining = lockoutUntil.difference(DateTime.now()).inSeconds;
      if (remaining > 0) {
        _startLockout(remainingSeconds: remaining, persist: false);
      } else {
        _attemptCount = 0;
        localAuth.clearOtpAttemptState(target);
      }
    }
  }

  void _startResendTimer() {
    _resendCountdownTimer?.cancel();
    setState(() => _resendTimer = _resendDelaySeconds);
    _resendCountdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendTimer > 0) {
        setState(() => _resendTimer--);
      } else {
        t.cancel();
      }
    });
  }

  void _startLockout({int? remainingSeconds, bool persist = true}) {
    final seconds = remainingSeconds ?? (_otpLockoutMinutes * 60);
    if (persist) {
      _localAuth?.saveOtpAttemptState(
        _sentTarget,
        attempts: _attemptCount,
        lockoutUntil: DateTime.now().add(Duration(seconds: seconds)),
      );
    }
    setState(() {
      _isLocked = true;
      _lockoutTimer = seconds;
    });
    _lockoutCountdownTimer?.cancel();
    _lockoutCountdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_lockoutTimer > 1) {
        setState(() => _lockoutTimer--);
      } else {
        t.cancel();
        _localAuth?.clearOtpAttemptState(_sentTarget);
        setState(() {
          _isLocked = false;
          _lockoutTimer = 0;
          _attemptCount = 0;
        });
      }
    });
  }

  void _verifyOtp(String otp) {
    if (_isLocked || otp.length != _otpLength) return;
    setState(() {
      _inlineError = null;
      _awaitingVerification = true;
    });
    if (_sentIsEmail) {
      context
          .read<AuthBloc>()
          .add(EmailOtpSubmitted(email: _sentTarget, otp: otp));
    } else {
      context
          .read<AuthBloc>()
          .add(OtpSubmitted(phone: _sentTarget, otp: otp));
    }
  }

  void _resendOtp() {
    if (_resendTimer > 0 || _isLocked) return;
    setState(() {
      _inlineError = null;
      _awaitingVerification = false;
    });
    if (_sentIsEmail) {
      context.read<AuthBloc>().add(ResendEmailOtpRequested(_sentTarget));
    } else {
      context.read<AuthBloc>().add(ResendOtpRequested(_sentTarget));
    }
  }

  Future<void> _saveNameAndFinish({required bool skip}) async {
    final user = _authenticatedUser;
    if (user == null) {
      Navigator.of(context).pop(null);
      return;
    }

    final name = skip ? '' : _nameController.text.trim();
    if (name.isEmpty) {
      Navigator.of(context).pop(user);
      return;
    }

    setState(() => _savingName = true);
    var updatedUser = user;
    try {
      if (sl.isRegistered<UserRepository>()) {
        await sl<UserRepository>().updateDisplayName(user.id, name);
      }
      updatedUser = user.copyWith(displayName: name);
      if (mounted) {
        context.read<AuthBloc>().add(DisplayNameLocallyUpdated(name));
      }
    } catch (_) {
      // Non-fatal: still finish auth flow cleanly.
    } finally {
      if (mounted) {
        setState(() => _savingName = false);
      }
    }

    if (mounted) {
      Navigator.of(context).pop(updatedUser);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AuthBloc, AuthState>(
      listener: (context, state) {
        if (state is AuthLoading || state is AuthVerifying) {
          setState(() {
            _isBusy = true;
            _inlineError = null;
          });
          return;
        }

        if (_isBusy) {
          setState(() => _isBusy = false);
        }

        if (state is AuthCodeSent) {
          if (_step == _AuthSheetStep.entry) {
            _enterOtpStep(state.phone, state.isEmail);
          } else {
            _startResendTimer();
            setState(() => _inlineError = null);
          }
        } else if (state is AuthSuccess) {
          _awaitingVerification = false;
          if (_sentTarget.isNotEmpty) {
            _localAuth?.clearOtpAttemptState(_sentTarget);
          }
          final needsName =
              state.isNewUser &&
              (state.user.displayName == null ||
                  state.user.displayName!.trim().isEmpty);
          if (needsName) {
            setState(() {
              _authenticatedUser = state.user;
              _step = _AuthSheetStep.name;
            });
          } else {
            Navigator.of(context).pop(state.user);
          }
        } else if (state is AuthFailure) {
          if (_step == _AuthSheetStep.otp && _awaitingVerification) {
            _awaitingVerification = false;
            _otpController.clear();
            _attemptCount++;
            final remaining = _maxOtpAttempts - _attemptCount;
            if (remaining <= 0) {
              _startLockout();
              setState(() {
                _inlineError =
                    'Too many failed attempts. Locked for $_otpLockoutMinutes minutes.';
              });
            } else {
              _localAuth?.saveOtpAttemptState(
                _sentTarget,
                attempts: _attemptCount,
              );
              setState(() {
                _inlineError =
                    '${state.message} ($remaining attempts left)';
              });
            }
          } else {
            setState(() => _inlineError = state.message);
          }
        }
      },
      child: Padding(
        padding: EdgeInsets.only(
          left: 22,
          right: 22,
          top: 14,
          bottom: MediaQuery.of(context).viewInsets.bottom + 22,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag handle
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Contextual header row
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.olivePillFill,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.olivePillBorder),
                    ),
                    child: Icon(
                      widget.spec.icon,
                      color: AppColors.primaryOlive,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.spec.badgeLabel,
                          style: AppTypography.uppercaseLabel(
                            fontSize: 10.5,
                            color: AppColors.primaryOlive,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.spec.title,
                          style: AppTypography.headingMedium(fontSize: 19),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _isBusy
                        ? null
                        : () => Navigator.of(context).pop(null),
                    icon: Icon(
                      Icons.close_rounded,
                      color: AppColors.secondaryText,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                widget.spec.reason,
                style: AppTypography.body(fontSize: 13.5),
              ),
              const SizedBox(height: 16),

              if (_inlineError != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: AppColors.error,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _inlineError!,
                          style: AppTypography.body(
                            fontSize: 12.5,
                            color: AppColors.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              if (_step == _AuthSheetStep.entry) _buildEntryStep(),
              if (_step == _AuthSheetStep.otp) _buildOtpStep(),
              if (_step == _AuthSheetStep.name) _buildNameStep(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEntryStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hasPrimaryTabAuth) ...[
          if (_getEnabledTabCount() > 1) ...[
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.divider),
              ),
              child: TabBar(
                controller: _tabController,
                indicator: BoxDecoration(
                  color: AppColors.navPill,
                  borderRadius: BorderRadius.circular(12),
                ),
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: Colors.transparent,
                labelColor: AppColors.primaryText,
                unselectedLabelColor: AppColors.secondaryText,
                labelStyle: GoogleFonts.manrope(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
                tabs: [
                  if (_enablePhoneAuth) const Tab(text: 'Phone'),
                  if (_enableEmailAuth) const Tab(text: 'Email'),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          _buildAuthForm(),
        ],
        if (_enableGoogleAuth) ...[
          if (_hasPrimaryTabAuth)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  Expanded(child: Container(height: 1, color: AppColors.divider)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      'OR',
                      style: AppTypography.uppercaseLabel(
                        fontSize: 11,
                        color: AppColors.mutedText,
                      ),
                    ),
                  ),
                  Expanded(child: Container(height: 1, color: AppColors.divider)),
                ],
              ),
            ),
          OutlinedButton.icon(
            onPressed: _isBusy
                ? null
                : () {
                    setState(() => _inlineError = null);
                    context
                        .read<AuthBloc>()
                        .add(const GoogleSignInRequested());
                  },
            icon: Icon(
              Icons.g_mobiledata_rounded,
              size: 26,
              color: AppColors.primaryOlive,
            ),
            label: Text(
              'Continue with Google',
              style: AppTypography.bodyStrong(),
            ),
          ),
        ],
        const SizedBox(height: 14),
        RichText(
          textAlign: TextAlign.center,
          text: TextSpan(
            style: AppTypography.body(fontSize: 11.5, color: AppColors.mutedText),
            children: [
              const TextSpan(text: 'By continuing you agree to our '),
              TextSpan(
                text: 'Terms',
                style: AppTypography.bodyStrong(
                  fontSize: 11.5,
                  color: AppColors.primaryOlive,
                ),
                recognizer: _termsTapRecognizer,
              ),
              const TextSpan(text: ' & '),
              TextSpan(
                text: 'Privacy Policy',
                style: AppTypography.bodyStrong(
                  fontSize: 11.5,
                  color: AppColors.primaryOlive,
                ),
                recognizer: _privacyTapRecognizer,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAuthForm() {
    if (_enablePhoneAuth && _enableEmailAuth) {
      return SizedBox(
        height: 158,
        child: TabBarView(
          controller: _tabController,
          children: [_buildPhoneForm(), _buildEmailForm()],
        ),
      );
    }
    if (_enablePhoneAuth) return _buildPhoneForm();
    return _buildEmailForm();
  }

  Widget _buildEmailForm() {
    return Form(
      key: _emailFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submitEmail(),
            style: AppTypography.bodyStrong(),
            decoration: InputDecoration(
              labelText: 'Email address',
              hintText: 'you@example.com',
              prefixIcon: Icon(
                Icons.email_outlined,
                color: AppColors.secondaryText,
              ),
            ),
            validator: (value) {
              final v = value?.trim() ?? '';
              if (v.isEmpty) return 'Please enter your email';
              if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
                return 'Please enter a valid email';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: _isBusy ? null : _submitEmail,
            child: _isBusy
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Send Verification Code'),
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneForm() {
    return Form(
      key: _phoneFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: AppColors.cardSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.divider),
                ),
                child: CountryCodePicker(
                  onChanged: (c) => _countryCode = c.dialCode ?? '+91',
                  initialSelection: 'IN',
                  favorite: const ['+91', '+1'],
                  showFlag: true,
                  textStyle: AppTypography.bodyStrong(fontSize: 13.5),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submitPhone(),
                  style: AppTypography.bodyStrong(),
                  decoration: const InputDecoration(
                    labelText: 'Phone number',
                    hintText: '9876543210',
                  ),
                  validator: (value) {
                    final digits =
                        (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                    if (digits.length < 7) return 'Enter a valid phone number';
                    return null;
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: _isBusy ? null : _submitPhone,
            child: _isBusy
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Send SMS Code'),
          ),
        ],
      ),
    );
  }

  Widget _buildOtpStep() {
    final pinTheme = PinTheme(
      width: 46,
      height: 54,
      textStyle: GoogleFonts.manrope(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: AppColors.primaryText,
      ),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.divider, width: 1.4),
      ),
    );

    final focusedTheme = pinTheme.copyWith(
      decoration: BoxDecoration(
        color: AppColors.olivePillFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primaryOlive, width: 2),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Enter the $_otpLength-digit code sent to $_sentTarget',
                style: AppTypography.bodyStrong(fontSize: 13.5),
              ),
            ),
            TextButton(
              onPressed: _isBusy
                  ? null
                  : () {
                      setState(() {
                        _step = _AuthSheetStep.entry;
                        _inlineError = null;
                      });
                    },
              child: const Text('Change'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Center(
          child: Pinput(
            controller: _otpController,
            focusNode: _otpFocusNode,
            length: _otpLength,
            enabled: !_isLocked && !_isBusy,
            defaultPinTheme: pinTheme,
            focusedPinTheme: focusedTheme,
            onCompleted: _verifyOtp,
          ),
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: (_isLocked || _isBusy)
              ? null
              : () => _verifyOtp(_otpController.text.trim()),
          child: _isBusy
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : const Text('Verify & Continue'),
        ),
        const SizedBox(height: 8),
        Center(
          child: _isLocked
              ? Text(
                  'Locked — try again in ${_lockoutTimer ~/ 60}:${(_lockoutTimer % 60).toString().padLeft(2, '0')}',
                  style: AppTypography.body(
                    fontSize: 12.5,
                    color: AppColors.error,
                  ),
                )
              : TextButton(
                  onPressed: (_resendTimer == 0 && !_isBusy) ? _resendOtp : null,
                  child: Text(
                    _resendTimer > 0
                        ? 'Resend code in ${_resendTimer}s'
                        : 'Resend verification code',
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildNameStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Welcome! What should we call you?',
          style: AppTypography.sectionTitle(fontSize: 16),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _nameController,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          style: AppTypography.bodyStrong(),
          decoration: InputDecoration(
            labelText: 'Your first name',
            prefixIcon: Icon(
              Icons.person_outline_rounded,
              color: AppColors.secondaryText,
            ),
          ),
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: _savingName ? null : () => _saveNameAndFinish(skip: false),
          child: _savingName
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : const Text('Save & Continue'),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: _savingName ? null : () => _saveNameAndFinish(skip: true),
          child: Text(
            'Skip for now',
            style: AppTypography.body(color: AppColors.secondaryText),
          ),
        ),
      ],
    );
  }
}
