import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';

/// Email inquiry categories available inside the Help Center.
enum SupportEmailCategory { help, bugReport, suggestion }

/// Help Center screen with email contact options (Help, Bug Reports,
/// Suggestions) and an option to rate the app.
class HelpCenterScreen extends StatelessWidget {
  /// Optional override used in tests to intercept outbound URI launches.
  final Future<bool> Function(Uri uri)? uriLauncher;

  const HelpCenterScreen({super.key, this.uriLauncher});

  static const String defaultSupportEmail = 'kumod353@gmail.com';
  static const String defaultPlayStoreUrl =
      'https://play.google.com/store/apps/details?id=com.confidentcam.confident_cam';

  static String resolveAppName() {
    if (sl.isRegistered<RemoteConfigService>()) {
      return sl<RemoteConfigService>().appName;
    }
    return AppConfig.appName;
  }

  static String resolveSupportEmail() {
    if (sl.isRegistered<RemoteConfigService>()) {
      return sl<RemoteConfigService>().supportEmail;
    }
    return defaultSupportEmail;
  }

  static String resolveStoreUrl() {
    String playUrl = defaultPlayStoreUrl;
    String iosUrl = '';
    if (sl.isRegistered<RemoteConfigService>()) {
      final rc = sl<RemoteConfigService>();
      playUrl = rc.playStoreUrl;
      iosUrl = rc.appStoreUrl;
    }
    if (!kIsWeb && Platform.isIOS && iosUrl.isNotEmpty) {
      return iosUrl;
    }
    return playUrl;
  }

  static String resolvePlatformLabel() {
    if (kIsWeb) return 'Web';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    return Platform.operatingSystem;
  }

  /// Builds a properly percent-encoded `mailto:` URI (using `%20` for spaces
  /// rather than `+`, which some mail apps render literally).
  static Uri buildSupportMailtoUri({
    required SupportEmailCategory category,
    String? toEmail,
    String? appName,
    String? appVersion,
    String? platformLabel,
  }) {
    final resolvedEmail = toEmail ?? resolveSupportEmail();
    final resolvedAppName = appName ?? resolveAppName();
    final resolvedVersion = appVersion ?? AppConfig.appVersion;
    final resolvedPlatform = platformLabel ?? resolvePlatformLabel();

    final String subject;
    final String body;
    switch (category) {
      case SupportEmailCategory.help:
        subject = 'Help Request - $resolvedAppName';
        body =
            'Hi $resolvedAppName team,\n\n'
            'I need help with:\n\n\n'
            '---\n'
            'App: $resolvedAppName v$resolvedVersion ($resolvedPlatform)\n';
        break;
      case SupportEmailCategory.bugReport:
        subject = 'Bug Report - $resolvedAppName';
        body =
            'Hi $resolvedAppName team,\n\n'
            'What happened:\n\n'
            'Steps to reproduce:\n'
            '1. \n'
            '2. \n\n'
            'Expected behavior:\n\n'
            '---\n'
            'App: $resolvedAppName v$resolvedVersion ($resolvedPlatform)\n';
        break;
      case SupportEmailCategory.suggestion:
        subject = 'Suggestion - $resolvedAppName';
        body =
            'Hi $resolvedAppName team,\n\n'
            'My suggestion or feature idea:\n\n\n'
            '---\n'
            'App: $resolvedAppName v$resolvedVersion ($resolvedPlatform)\n';
        break;
    }

    final encodedQuery = <String, String>{
      'subject': subject,
      'body': body,
    }.entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');

    return Uri(scheme: 'mailto', path: resolvedEmail, query: encodedQuery);
  }

  Future<bool> _launch(Uri uri) async {
    if (uriLauncher != null) {
      return uriLauncher!(uri);
    }
    try {
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  Future<void> _sendEmail(
    BuildContext context,
    SupportEmailCategory category,
  ) async {
    final email = resolveSupportEmail();
    final uri = buildSupportMailtoUri(category: category, toEmail: email);
    final launched = await _launch(uri);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No email app found. Contact us at $email'),
          action: SnackBarAction(
            label: 'Copy',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: email));
            },
          ),
        ),
      );
    }
  }

  Future<void> _rateApp(BuildContext context) async {
    final uri = Uri.parse(resolveStoreUrl());
    final launched = await _launch(uri);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Could not open the app store link.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  void _copySupportEmail(BuildContext context, String email) {
    Clipboard.setData(ClipboardData(text: email));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied $email to clipboard'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final appName = resolveAppName();
    final supportEmail = resolveSupportEmail();
    final isIosStore =
        !kIsWeb &&
        Platform.isIOS &&
        sl.isRegistered<RemoteConfigService>() &&
        sl<RemoteConfigService>().appStoreUrl.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Help Center'),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'How can we help?',
                style: AppTypography.headingMedium(fontSize: 22),
              ),
              const SizedBox(height: 6),
              Text(
                'Choose a topic below to open your email app with a pre-filled message, or leave us a rating.',
                style: AppTypography.body(fontSize: 13.5),
              ),
              const SizedBox(height: 22),

              // Contact Us by Email
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  'CONTACT US BY EMAIL',
                  style: AppTypography.uppercaseLabel(
                    fontSize: 11.5,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              SageCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    _HelpOptionTile(
                      icon: Icons.help_outline_rounded,
                      title: 'Get Help',
                      subtitle:
                          'Questions about your account, scripts, or app features',
                      onTap:
                          () => _sendEmail(context, SupportEmailCategory.help),
                    ),
                    const Divider(height: 1),
                    _HelpOptionTile(
                      icon: Icons.bug_report_outlined,
                      title: 'Report a Bug',
                      subtitle:
                          'Something not working right? Share what happened',
                      onTap:
                          () => _sendEmail(
                            context,
                            SupportEmailCategory.bugReport,
                          ),
                    ),
                    const Divider(height: 1),
                    _HelpOptionTile(
                      icon: Icons.lightbulb_outline_rounded,
                      title: 'Share a Suggestion',
                      subtitle:
                          'Request a feature or share ideas to improve the app',
                      onTap:
                          () => _sendEmail(
                            context,
                            SupportEmailCategory.suggestion,
                          ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Direct support email strip with Copy button
              SageCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.mail_outline_rounded,
                      size: 18,
                      color: AppColors.primaryOlive,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Support Email',
                            style: AppTypography.body(
                              fontSize: 11.5,
                              color: AppColors.secondaryText,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            supportEmail,
                            style: AppTypography.bodyStrong(fontSize: 13.5),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _copySupportEmail(context, supportEmail),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primaryOlive,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // Rate the App
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  'RATE THE APP',
                  style: AppTypography.uppercaseLabel(
                    fontSize: 11.5,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              SageCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.olivePillFill,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.olivePillBorder,
                            ),
                          ),
                          child: Icon(
                            Icons.star_rounded,
                            color: AppColors.primaryOlive,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Enjoying $appName?',
                                style: AppTypography.sectionTitle(
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'A quick rating helps more creators discover the app.',
                                style: AppTypography.body(fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => _rateApp(context),
                        icon: const Icon(Icons.star_outline_rounded, size: 20),
                        label: Text(
                          isIosStore
                              ? 'Rate on the App Store'
                              : 'Rate the App',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HelpOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HelpOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: AppColors.olivePillFill,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.olivePillBorder),
        ),
        child: Icon(icon, color: AppColors.primaryOlive, size: 20),
      ),
      title: Text(title, style: AppTypography.bodyStrong(fontSize: 15)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(subtitle, style: AppTypography.body(fontSize: 12.5)),
      ),
      trailing: Icon(
        Icons.mail_outline_rounded,
        color: AppColors.secondaryText,
        size: 19,
      ),
      onTap: onTap,
    );
  }
}
