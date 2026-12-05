import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pinput/pinput.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/datasources/local/hive_auth_datasource.dart';
import '../../../domain/repositories/user_repository.dart';
import '../../bloc/auth/auth_bloc.dart';
import '../../bloc/auth/auth_event.dart';
import '../../bloc/auth/auth_state.dart';

/// OTP verification screen in the minimalist sage & olive design system.
class OtpVerificationScreen extends StatefulWidget {
  final String phone;
  final bool isEmail;

  const OtpVerificationScreen({
    super.key,
    required this.phone,
    this.isEmail = false,
  });

  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen> {
  final _otpController = TextEditingController();
  final _focusNode = FocusNode();
  int _resendTimer = 0;
  Timer? _resendCountdownTimer;
  Timer? _lockoutCountdownTimer;
  int _attemptCount = 0;
  bool _isLocked = false;
  int _lockoutTimer = 0;
  bool _awaitingVerification = false;
  bool _isResending = false;
  RemoteConfigService? _remoteConfigInstance;

  RemoteConfigService? get _remoteConfig =>
      _remoteConfigInstance ??
      (sl.isRegistered<RemoteConfigService>() ? sl<RemoteConfigService>() : null);

  HiveAuthDataSource? get _localAuth =>
      sl.isRegistered<HiveAuthDataSource>() ? sl<HiveAuthDataSource>() : null;

  int get _otpLength => _remoteConfig?.otpLength ?? AppConfig.otpLength;
  int get _resendDelaySeconds =>
      _remoteConfig?.otpResendDelaySeconds ?? AppConfig.otpResendDelaySeconds;
  int get _maxOtpAttempts =>
      _remoteConfig?.maxOtpAttempts ?? AppConfig.maxOtpAttempts;
  int get _otpLockoutMinutes =>
      _remoteConfig?.otpLockoutMinutes ?? AppConfig.otpLockoutMinutes;

  @override
  void initState() {
    super.initState();
    if (sl.isRegistered<RemoteConfigService>()) {
      _remoteConfigInstance = sl<RemoteConfigService>();
      _remoteConfigInstance!.addListener(_onRemoteConfigChanged);
    }
    _resendTimer = _resendDelaySeconds;
    _lockoutTimer = _otpLockoutMinutes * 60;
    _restorePersistedLockoutState();
    _startResendTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isLocked) {
        _focusNode.requestFocus();
      }
    });
  }

  void _onRemoteConfigChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _restorePersistedLockoutState() {
    final localAuth = _localAuth;
    if (localAuth == null) return;
    _attemptCount = localAuth.getOtpAttempts(widget.phone);
    final lockoutUntil = localAuth.getOtpLockoutUntil(widget.phone);
    if (lockoutUntil != null) {
      final remainingSeconds =
          lockoutUntil.difference(DateTime.now()).inSeconds;
      if (remainingSeconds > 0) {
        _startLockout(remainingSeconds: remainingSeconds, persist: false);
      } else {
        _attemptCount = 0;
        localAuth.clearOtpAttemptState(widget.phone);
      }
    }
  }

  @override
  void dispose() {
    _remoteConfigInstance?.removeListener(_onRemoteConfigChanged);
    EasyLoading.dismiss();
    _resendCountdownTimer?.cancel();
    _lockoutCountdownTimer?.cancel();
    _otpController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _startResendTimer() {
    _resendCountdownTimer?.cancel();
    setState(() => _resendTimer = _resendDelaySeconds);
    _resendCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendTimer > 0) {
        setState(() => _resendTimer--);
      } else {
        timer.cancel();
      }
    });
  }

  void _verifyOtp(String otp) {
    if (_isLocked) return;
    if (otp.length == _otpLength) {
      _awaitingVerification = true;
      if (widget.isEmail) {
        context
            .read<AuthBloc>()
            .add(EmailOtpSubmitted(email: widget.phone, otp: otp));
      } else {
        context
            .read<AuthBloc>()
            .add(OtpSubmitted(phone: widget.phone, otp: otp));
      }
    }
  }

  void _startLockout({int? remainingSeconds, bool persist = true}) {
    final seconds = remainingSeconds ?? (_otpLockoutMinutes * 60);
    if (persist) {
      _localAuth?.saveOtpAttemptState(
        widget.phone,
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
        _localAuth?.clearOtpAttemptState(widget.phone);
        setState(() {
          _isLocked = false;
          _lockoutTimer = 0;
          _attemptCount = 0;
        });
      }
    });
  }

  void _showNameCollectionSheet(BuildContext context, String userId) {
    final nameController = TextEditingController();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: AppColors.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 24,
            left: 24,
            right: 24,
            top: 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Welcome! What should we call you?',
                style: AppTypography.headingMedium(fontSize: 20),
              ),
              const SizedBox(height: 8),
              Text(
                'Your name will appear on your dashboard. You can change it later in Settings.',
                style: AppTypography.body(),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: nameController,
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
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () async {
                  final name = nameController.text.trim();
                  Navigator.of(sheetCtx).pop();
                  if (name.isNotEmpty) {
                    EasyLoading.show(status: 'Saving...');
                    try {
                      await sl<UserRepository>()
                          .updateDisplayName(userId, name);
                      if (context.mounted) {
                        context.read<AuthBloc>().add(
                              DisplayNameLocallyUpdated(name),
                            );
                      }
                    } catch (_) {
                    } finally {
                      EasyLoading.dismiss();
                    }
                  }
                  if (context.mounted) {
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  }
                },
                child: Text('Save & Continue'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  if (context.mounted) {
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  }
                },
                child: Text(
                  'Skip for now',
                  style: AppTypography.body(color: AppColors.secondaryText),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _resendOtp() {
    if (_resendTimer == 0 && !_isLocked) {
      _awaitingVerification = false;
      _isResending = true;
      if (widget.isEmail) {
        context.read<AuthBloc>().add(ResendEmailOtpRequested(widget.phone));
      } else {
        context.read<AuthBloc>().add(ResendOtpRequested(widget.phone));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final defaultPinTheme = PinTheme(
      width: 50,
      height: 58,
      textStyle: GoogleFonts.manrope(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        color: AppColors.primaryText,
      ),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider, width: 1.4),
      ),
    );

    final focusedPinTheme = defaultPinTheme.copyWith(
      decoration: BoxDecoration(
        color: AppColors.olivePillFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primaryOlive,
          width: 2.0,
        ),
      ),
    );

    return BlocListener<AuthBloc, AuthState>(
      listener: (context, state) {
        if (state is AuthVerifying) {
          EasyLoading.show(status: 'Verifying...');
        } else if (state is AuthLoading && _isResending) {
          EasyLoading.show(status: 'Resending code...');
        } else {
          EasyLoading.dismiss();
        }

        if (state is AuthCodeSent) {
          _isResending = false;
          _startResendTimer();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Verification code resent!'),
              backgroundColor: AppColors.secondaryGreen,
            ),
          );
        } else if (state is AuthSuccess) {
          _isResending = false;
          _awaitingVerification = false;
          _localAuth?.clearOtpAttemptState(widget.phone);
          if (state.isNewUser) {
            _showNameCollectionSheet(context, state.user.id);
          } else {
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
        } else if (state is AuthFailure) {
          _isResending = false;
          if (_awaitingVerification) {
            _awaitingVerification = false;
            _otpController.clear();
            _attemptCount++;
            final remaining = _maxOtpAttempts - _attemptCount;
            if (remaining <= 0) {
              _startLockout();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Too many failed attempts. Locked for $_otpLockoutMinutes minutes.',
                  ),
                  backgroundColor: AppColors.error,
                  duration: const Duration(seconds: 5),
                ),
              );
            } else {
              _localAuth?.saveOtpAttemptState(
                widget.phone,
                attempts: _attemptCount,
              );
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('${state.message} ($remaining attempts left)'),
                  backgroundColor: AppColors.error,
                ),
              );
            }
          } else {
            // Failure from resend request — do not burn verification attempts
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(state.message),
                backgroundColor: AppColors.error,
              ),
            );
          }
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text('Verification'),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cardInnerWidth =
                  (constraints.maxWidth - 44 - 48).clamp(180.0, double.infinity);
              final pinGap = _otpLength > 6 ? 5.0 : 7.0;
              final pinWidth =
                  ((cardInnerWidth - (_otpLength - 1) * pinGap) / _otpLength)
                      .clamp(32.0, 50.0);
              final pinHeight = (pinWidth * 1.16).clamp(44.0, 58.0);
              final responsivePinTheme = defaultPinTheme.copyWith(
                width: pinWidth,
                height: pinHeight,
              );
              final responsiveFocusedTheme = focusedPinTheme.copyWith(
                width: pinWidth,
                height: pinHeight,
              );

              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(22),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 44).clamp(
                      0.0,
                      double.infinity,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SageCard(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Icon(
                                  Icons.shield_outlined,
                                  color: AppColors.secondaryGreen,
                                  size: 20,
                                ),
                                Text(
                                  'ONE-TIME PASSCODE',
                                  style: AppTypography.uppercaseLabel(
                                    fontSize: 11,
                                    color: AppColors.secondaryText,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Container(height: 1.2, color: AppColors.divider),
                            const SizedBox(height: 18),
                            Text(
                              widget.isEmail
                                  ? 'Verify your email'
                                  : 'Verify your number',
                              style: AppTypography.headingLarge(fontSize: 24),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Enter the $_otpLength-digit code sent to',
                              style: AppTypography.body(),
                            ),
                            const SizedBox(height: 8),
                            OlivePillBadge(
                              label: widget.phone,
                              icon: widget.isEmail
                                  ? Icons.email_outlined
                                  : Icons.phone_outlined,
                            ),
                            const SizedBox(height: 24),
                            Center(
                              child: Pinput(
                                controller: _otpController,
                                focusNode: _focusNode,
                                length: _otpLength,
                                enabled: !_isLocked,
                                separatorBuilder: (_) =>
                                    SizedBox(width: pinGap),
                                defaultPinTheme: responsivePinTheme,
                                focusedPinTheme: responsiveFocusedTheme,
                                submittedPinTheme: responsivePinTheme,
                                onCompleted: _verifyOtp,
                                cursor: Container(
                                  width: 2,
                                  height: 22,
                                  color: AppColors.primaryOlive,
                                ),
                                showCursor: true,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Center(
                              child: _resendTimer > 0
                                  ? Text(
                                      'Resend code in $_resendTimer seconds',
                                      style: AppTypography.body(
                                        fontSize: 13.5,
                                        color: AppColors.secondaryText,
                                      ),
                                    )
                                  : TextButton(
                                      onPressed: _resendOtp,
                                      child: Text('Resend Code'),
                                    ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 20),
                          if (_isLocked)
                            Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppColors.errorTint,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.error.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.lock_clock_outlined,
                                    color: AppColors.error,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Too many attempts. Try again in ${_lockoutTimer ~/ 60}:${(_lockoutTimer % 60).toString().padLeft(2, '0')}',
                                      style: AppTypography.body(
                                        color: AppColors.error,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ElevatedButton(
                            onPressed: _isLocked
                                ? null
                                : () => _verifyOtp(_otpController.text),
                            child: Text('Verify & Continue'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
