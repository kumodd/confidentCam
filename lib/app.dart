import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:url_launcher/url_launcher.dart';

import 'core/auth/auth_status.dart';
import 'core/config/app_config.dart';
import 'core/config/remote_config_service.dart';
import 'core/constants/app_constants.dart';
import 'core/di/injection_container.dart';
import 'core/theme/app_theme.dart';
import 'data/datasources/local/hive_settings_datasource.dart';
import 'domain/repositories/progress_repository.dart';
import 'presentation/bloc/auth/auth_bloc.dart';
import 'presentation/bloc/auth/auth_event.dart';
import 'presentation/bloc/auth/auth_state.dart';
import 'presentation/bloc/daily_challenge/daily_challenge_bloc.dart';
import 'presentation/bloc/daily_challenge/daily_challenge_event.dart';
import 'presentation/bloc/network/network_bloc.dart';
import 'presentation/bloc/progress/progress_bloc.dart';
import 'presentation/bloc/warmup/warmup_bloc.dart';
import 'presentation/bloc/warmup/warmup_event.dart';
import 'presentation/screens/onboarding/app_intro_onboarding_screen.dart';
import 'presentation/screens/progress/dashboard_screen.dart';
import 'presentation/screens/splash/splash_screen.dart';
import 'presentation/widgets/common/network_status_banner.dart';
import 'services/auth_gate_service.dart';
import 'services/in_app_update_service.dart';
import 'services/video_storage_service.dart';

class App extends StatefulWidget {
  const App({super.key});

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  InAppUpdateService? _inAppUpdateService;
  String? _lastShownUpdateError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncPlatformBrightness();
    if (sl.isRegistered<InAppUpdateService>()) {
      _inAppUpdateService = sl<InAppUpdateService>();
      _inAppUpdateService!.addListener(_onInAppUpdateChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _inAppUpdateService?.checkForUpdateOnLaunch();
      });
    }
  }

  @override
  void dispose() {
    _inAppUpdateService?.removeListener(_onInAppUpdateChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onInAppUpdateChanged() {
    if (!mounted) return;
    final service = _inAppUpdateService;
    if (service == null) return;

    final error = service.lastErrorMessage;
    if (service.phase == InAppUpdatePhase.failed &&
        error != null &&
        error != _lastShownUpdateError) {
      _lastShownUpdateError = error;
      _scaffoldMessengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(error),
            duration: const Duration(seconds: 4),
          ),
        );
      service.clearError();
    }
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    setState(_syncPlatformBrightness);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      if (sl.isRegistered<RemoteConfigService>()) {
        sl<RemoteConfigService>().refresh();
      }
      _inAppUpdateService?.handleAppResumed();
    }
  }

  void _syncPlatformBrightness() {
    final brightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final isDark = brightness == Brightness.dark;
    AppColors.setDark(isDark);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.systemOverlayStyle);
    EasyLoading.instance
      ..progressColor = AppColors.primaryOlive
      ..backgroundColor = AppColors.cardSurface
      ..indicatorColor = AppColors.primaryOlive
      ..textColor = AppColors.primaryText;
  }

  @override
  Widget build(BuildContext context) {
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final isDark = platformBrightness == Brightness.dark;
    if (AppColors.isDark != isDark) {
      AppColors.setDark(isDark);
      SystemChrome.setSystemUIOverlayStyle(AppTheme.systemOverlayStyle);
    }
    final appTitle =
        sl.isRegistered<RemoteConfigService>()
            ? sl<RemoteConfigService>().appName
            : AppConfig.appName;
    final easyLoadingInit = EasyLoading.init();
    return MaterialApp(
      title: appTitle,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      builder: (context, child) {
        return easyLoadingInit(context, child);
      },
      home: _AuthWrapper(key: ValueKey('auth_wrapper_$isDark')),
    );
  }
}

/// Guest-First root wrapper:
/// - Launches into [DashboardScreen] in `GUEST` mode when no session exists.
/// - Never forces a mandatory [LoginScreen] wall.
/// - Synchronizes [VideoStorageService] scope, resets user-scoped BLoCs on
///   logout, revalidates offline sessions and flushes authenticated offline
///   queues when connectivity returns, and displays non-blocking session-expired
///   and update banners.
class _AuthWrapper extends StatefulWidget {
  const _AuthWrapper({super.key});

  @override
  State<_AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<_AuthWrapper> {
  bool _checkingIntro = true;
  bool _hasSeenIntro = false;

  @override
  void initState() {
    super.initState();
    _checkIntroStatus();
  }

  Future<void> _checkIntroStatus() async {
    try {
      final settingsDataSource = sl<HiveSettingsDataSource>();
      final seen = settingsDataSource.getSetting<bool>(
            AppConstants.hasSeenIntroOnboardingKey,
          ) ??
          false;
      if (mounted) {
        setState(() {
          _hasSeenIntro = seen;
          _checkingIntro = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _hasSeenIntro = true;
          _checkingIntro = false;
        });
      }
    }
  }

  void _syncScopeAndBlocs(BuildContext context, AuthState state) {
    // Keep private local video folder strictly scoped to active user or guest.
    if (sl.isRegistered<VideoStorageService>() &&
        state.status != AuthStatus.initializing &&
        state.status != AuthStatus.loggingOut) {
      sl<VideoStorageService>().setActiveScope(state.activeScopeId);
    }

    if (state is AuthLoggedOut) {
      // Reset all user-scoped BLoCs so Account A's data never bleeds into
      // Guest mode or Account B, while preserving device teleprompter/camera
      // settings in SettingsBloc!
      context.read<ProgressBloc>().add(const ProgressReset());
      context.read<WarmupBloc>().add(const WarmupReset());
      context.read<DailyChallengeBloc>().add(const DailyChallengeReset());

      // Immediately load Guest local progress & warmups.
      context.read<ProgressBloc>().add(
            const ProgressLoaded(AppConstants.guestScopeId),
          );
      context.read<WarmupBloc>().add(
            const WarmupStatusLoaded(AppConstants.guestScopeId),
          );
    } else if (state is AuthSuccess) {
      context.read<ProgressBloc>().add(ProgressLoaded(state.user.id));
      context.read<WarmupBloc>().add(WarmupStatusLoaded(state.user.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final remoteConfig =
        sl.isRegistered<RemoteConfigService>()
            ? sl<RemoteConfigService>()
            : null;

    Widget buildMainContent() {
      if (remoteConfig != null) {
        if (remoteConfig.maintenanceMode) {
          return _MaintenanceScreen(
            onRetry: () => remoteConfig.refresh(force: true),
          );
        }
        if (remoteConfig.needsForceUpdate(AppConfig.appVersion)) {
          final storeUrl =
              Platform.isIOS && remoteConfig.appStoreUrl.isNotEmpty
                  ? remoteConfig.appStoreUrl
                  : remoteConfig.playStoreUrl;
          return _ForceUpdateScreen(
            message: remoteConfig.forceUpdateMessage,
            storeUrl: storeUrl,
          );
        }
      }

      return BlocListener<NetworkBloc, NetworkState>(
        listener: (context, netState) {
          if (netState is NetworkConnected) {
            final authState = context.read<AuthBloc>().state;
            if (authState is AuthSuccess) {
              if (authState.isOfflineCached) {
                context
                    .read<AuthBloc>()
                    .add(const AuthRevalidateSessionRequested());
              }
              // Sync offline queue ONLY when authenticated (never in Guest mode).
              if (sl.isRegistered<ProgressRepository>()) {
                sl<ProgressRepository>().syncOfflineProgress(
                  userId: authState.user.id,
                );
              }
            }
          }
        },
        child: BlocConsumer<AuthBloc, AuthState>(
          listener: _syncScopeAndBlocs,
          buildWhen: (previous, current) {
            // Keep DashboardScreen mounted across GUEST <-> AUTHENTICATED and
            // transient form states so contextual login never loses UI state!
            return previous.status == AuthStatus.initializing ||
                current.status == AuthStatus.initializing;
          },
          builder: (context, state) {
            if (_checkingIntro || state.status == AuthStatus.initializing) {
              return const SplashScreen();
            }

            if (!_hasSeenIntro) {
              return AppIntroOnboardingScreen(
                onFinished: () {
                  setState(() => _hasSeenIntro = true);
                },
              );
            }

            return DashboardScreen(
              key: ValueKey('dashboard_${AppColors.isDark}'),
              user: state.currentUser,
              isNewUser: state is AuthSuccess && state.isNewUser,
            );
          },
        ),
      );
    }

    final inAppUpdate =
        sl.isRegistered<InAppUpdateService>() ? sl<InAppUpdateService>() : null;

    return Stack(
      children: [
        if (remoteConfig != null)
          ListenableBuilder(
            listenable: remoteConfig,
            builder: (_, __) => buildMainContent(),
          )
        else
          buildMainContent(),

        // Offline network banner
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: BlocBuilder<NetworkBloc, NetworkState>(
            builder: (context, state) {
              if (state is NetworkDisconnected) {
                return const SafeArea(
                  bottom: false,
                  child: NetworkStatusBanner(),
                );
              }
              return const SizedBox.shrink();
            },
          ),
        ),

        // Non-blocking Session Expired banner (never crashes or drops drafts)
        Positioned(
          left: 16,
          right: 16,
          bottom: 84,
          child: BlocBuilder<AuthBloc, AuthState>(
            buildWhen: (prev, curr) =>
                prev.isSessionExpired != curr.isSessionExpired,
            builder: (context, authState) {
              if (!authState.isSessionExpired) {
                return const SizedBox.shrink();
              }
              final msg = authState is AuthSessionExpired
                  ? authState.message
                  : 'Your session expired. Sign in again to keep syncing.';
              return SafeArea(
                top: false,
                child: _SessionExpiredBanner(
                  message: msg,
                  onSignIn: () {
                    AuthGateService.requireAuthentication(
                      context,
                      spec: AuthPromptSpec.reauthenticateSession(),
                      onAuthenticated: (_) {},
                    );
                  },
                  onContinueAsGuest: () {
                    context
                        .read<AuthBloc>()
                        .add(const ContinueAsGuestRequested());
                  },
                ),
              );
            },
          ),
        ),

        // Flexible Play Store update ready banner
        if (inAppUpdate != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: ListenableBuilder(
              listenable: inAppUpdate,
              builder: (_, __) {
                if (!inAppUpdate.shouldShowRestartPrompt) {
                  return const SizedBox.shrink();
                }
                return SafeArea(
                  top: false,
                  child: _FlexibleUpdateReadyBanner(
                    onRestart: () => inAppUpdate.completeUpdate(),
                    onLater: () => inAppUpdate.dismissRestartPrompt(),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _SessionExpiredBanner extends StatelessWidget {
  final String message;
  final VoidCallback onSignIn;
  final VoidCallback onContinueAsGuest;

  const _SessionExpiredBanner({
    required this.message,
    required this.onSignIn,
    required this.onContinueAsGuest,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: SageCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        borderColor: AppColors.error,
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.lock_clock_outlined,
                color: AppColors.error,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Session Expired',
                    style: AppTypography.bodyStrong(fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message,
                    style: AppTypography.body(fontSize: 12),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onContinueAsGuest,
              child: const Text('Guest'),
            ),
            const SizedBox(width: 4),
            ElevatedButton(
              onPressed: onSignIn,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Sign In'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FlexibleUpdateReadyBanner extends StatelessWidget {
  final VoidCallback onRestart;
  final VoidCallback onLater;

  const _FlexibleUpdateReadyBanner({
    required this.onRestart,
    required this.onLater,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: SageCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        borderColor: AppColors.primaryOlive,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.olivePillFill,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.olivePillBorder),
              ),
              child: Icon(
                Icons.system_update_alt_rounded,
                color: AppColors.primaryOlive,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Update ready to install',
                    style: AppTypography.bodyStrong(fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Restart the app to apply the latest update.',
                    style: AppTypography.body(fontSize: 12.5),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onLater,
              child: const Text('Later'),
            ),
            const SizedBox(width: 4),
            ElevatedButton(
              onPressed: onRestart,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Restart'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MaintenanceScreen extends StatelessWidget {
  final Future<bool> Function() onRetry;

  const _MaintenanceScreen({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SageCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppColors.olivePillFill,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.olivePillBorder),
                    ),
                    child: Icon(
                      Icons.construction_rounded,
                      color: AppColors.primaryOlive,
                      size: 36,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Under Maintenance',
                    style: AppTypography.headingLarge(fontSize: 22),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'We are making improvements to ConfidentCam. Please check back in a few minutes.',
                    style: AppTypography.body(),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        onRetry();
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 19),
                      label: const Text('Check Again'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ForceUpdateScreen extends StatelessWidget {
  final String message;
  final String storeUrl;

  const _ForceUpdateScreen({
    required this.message,
    required this.storeUrl,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SageCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppColors.olivePillFill,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.olivePillBorder),
                    ),
                    child: Icon(
                      Icons.system_update_rounded,
                      color: AppColors.primaryOlive,
                      size: 36,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Update Required',
                    style: AppTypography.headingLarge(fontSize: 22),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    message,
                    style: AppTypography.body(),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        if (storeUrl.isEmpty) return;
                        final uri = Uri.tryParse(storeUrl);
                        if (uri != null && await canLaunchUrl(uri)) {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 19),
                      label: const Text('Update Now'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
