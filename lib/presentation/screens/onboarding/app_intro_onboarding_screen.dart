import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/datasources/local/hive_settings_datasource.dart';

/// Minimal 3-slide intro onboarding with one clear thought per screen.
class AppIntroOnboardingScreen extends StatefulWidget {
  final VoidCallback? onFinished;

  const AppIntroOnboardingScreen({super.key, this.onFinished});

  @override
  State<AppIntroOnboardingScreen> createState() =>
      _AppIntroOnboardingScreenState();
}

class _AppIntroOnboardingScreenState extends State<AppIntroOnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  static const _slides = [
    _IntroSlideData(
      icon: Icons.videocam_rounded,
      eyebrow: '30-DAY HABIT',
      title: 'One short video a day',
      description:
          'Build calm, natural camera confidence in 30 days — one guided take at a time.',
    ),
    _IntroSlideData(
      icon: Icons.auto_stories_rounded,
      eyebrow: 'WARMUPS & TELEPROMPTER',
      title: 'Warm up, read, record',
      description:
          'Start with 3 quick warmups, then speak effortlessly with a built-in teleprompter right by your lens.',
    ),
    _IntroSlideData(
      icon: Icons.video_library_rounded,
      eyebrow: 'PRIVATE & YOURS',
      title: 'Review, save, or share',
      description:
          'Preview every take to retake or save it privately on your device — export to Gallery or share anytime.',
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _completeIntro() async {
    try {
      final settingsDataSource = sl<HiveSettingsDataSource>();
      await settingsDataSource.saveSetting(
        AppConstants.hasSeenIntroOnboardingKey,
        true,
      );
    } catch (_) {}

    if (widget.onFinished != null) {
      widget.onFinished!();
    } else if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _nextPage() {
    if (_currentPage < _slides.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _completeIntro();
    }
  }

  void _prevPage() {
    if (_currentPage > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _currentPage == _slides.length - 1;
    final appName =
        sl.isRegistered<RemoteConfigService>()
            ? sl<RemoteConfigService>().appName
            : AppConfig.appName;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Minimal top bar: step indicator + Skip
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 14, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    appName,
                    style: GoogleFonts.manrope(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryText,
                    ),
                  ),
                  TextButton(
                    onPressed: _completeIntro,
                    child: Text(
                      isLast ? 'Done' : 'Skip',
                      style: GoogleFonts.manrope(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.secondaryGreen,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Minimal centered slides
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _slides.length,
                onPageChanged: (index) => setState(() => _currentPage = index),
                itemBuilder: (context, index) => _buildSlide(_slides[index]),
              ),
            ),

            // Bottom pagination dots & clean actions
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_slides.length, (index) {
                      final active = index == _currentPage;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: active ? 26 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color:
                              active
                                  ? AppColors.primaryOlive
                                  : AppColors.divider,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      if (_currentPage > 0) ...[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _prevPage,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: AppColors.cardSurface,
                              foregroundColor: AppColors.primaryText,
                              side: BorderSide(
                                color: AppColors.divider,
                                width: 1.3,
                              ),
                            ),
                            child: const Text('Back'),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: _nextPage,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryOlive,
                            foregroundColor: AppColors.background,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(isLast ? 'Get Started' : 'Continue'),
                              const SizedBox(width: 8),
                              Icon(
                                isLast
                                    ? Icons.check_rounded
                                    : Icons.arrow_forward_rounded,
                                size: 19,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlide(_IntroSlideData slide) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              color: AppColors.olivePillFill,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.olivePillBorder, width: 1.6),
            ),
            child: Icon(
              slide.icon,
              size: 48,
              color: AppColors.primaryOlive,
            ),
          ),
          const SizedBox(height: 28),
          Text(
            slide.eyebrow,
            style: AppTypography.uppercaseLabel(
              fontSize: 11.5,
              color: AppColors.secondaryGreen,
              letterSpacing: 1.6,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          Text(
            slide.title,
            style: AppTypography.headingLarge(fontSize: 28),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          Text(
            slide.description,
            style: AppTypography.body(
              fontSize: 15.5,
              color: AppColors.secondaryText,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _IntroSlideData {
  final IconData icon;
  final String eyebrow;
  final String title;
  final String description;

  const _IntroSlideData({
    required this.icon,
    required this.eyebrow,
    required this.title,
    required this.description,
  });
}
