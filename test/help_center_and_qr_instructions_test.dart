import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:confident_cam/presentation/screens/auth/qr_scanner_screen.dart';
import 'package:confident_cam/presentation/screens/settings/help_center_screen.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('HelpCenterScreen.buildSupportMailtoUri', () {
    test('builds percent-encoded mailto URIs for help, bug report, and suggestion', () {
      final helpUri = HelpCenterScreen.buildSupportMailtoUri(
        category: SupportEmailCategory.help,
        toEmail: 'kumod353@gmail.com',
        appName: 'Confident Creator',
        appVersion: '1.2.5',
        platformLabel: 'Android',
      );
      expect(helpUri.scheme, 'mailto');
      expect(helpUri.path, 'kumod353@gmail.com');
      expect(helpUri.query, isNot(contains('+')));
      expect(helpUri.queryParameters['subject'], 'Help Request - Confident Creator');
      expect(helpUri.queryParameters['body'], contains('I need help with:'));
      expect(helpUri.queryParameters['body'], contains('v1.2.5 (Android)'));

      final bugUri = HelpCenterScreen.buildSupportMailtoUri(
        category: SupportEmailCategory.bugReport,
        toEmail: 'kumod353@gmail.com',
        appName: 'Confident Creator',
        appVersion: '1.2.5',
        platformLabel: 'Android',
      );
      expect(bugUri.scheme, 'mailto');
      expect(bugUri.query, isNot(contains('+')));
      expect(bugUri.queryParameters['subject'], 'Bug Report - Confident Creator');
      expect(bugUri.queryParameters['body'], contains('Steps to reproduce:'));

      final suggestionUri = HelpCenterScreen.buildSupportMailtoUri(
        category: SupportEmailCategory.suggestion,
        toEmail: 'kumod353@gmail.com',
        appName: 'Confident Creator',
        appVersion: '1.2.5',
        platformLabel: 'Android',
      );
      expect(suggestionUri.scheme, 'mailto');
      expect(suggestionUri.query, isNot(contains('+')));
      expect(
        suggestionUri.queryParameters['subject'],
        'Suggestion - Confident Creator',
      );
      expect(
        suggestionUri.queryParameters['body'],
        contains('My suggestion or feature idea:'),
      );
    });
  });

  group('HelpCenterScreen widget', () {
    testWidgets(
      'displays email options for help, bug reports, suggestions, and rate the app',
      (tester) async {
        final launchedUris = <Uri>[];

        await tester.pumpWidget(
          MaterialApp(
            home: HelpCenterScreen(
              uriLauncher: (uri) async {
                launchedUris.add(uri);
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Help Center'), findsOneWidget);
        expect(find.text('Get Help'), findsOneWidget);
        expect(find.text('Report a Bug'), findsOneWidget);
        expect(find.text('Share a Suggestion'), findsOneWidget);
        expect(find.text(HelpCenterScreen.defaultSupportEmail), findsOneWidget);
        expect(find.text('Rate the App'), findsOneWidget);

        await tester.tap(find.text('Get Help'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Report a Bug'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Share a Suggestion'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Rate the App'));
        await tester.tap(find.text('Rate the App'));
        await tester.pumpAndSettle();

        expect(launchedUris.length, 4);
        expect(launchedUris[0].scheme, 'mailto');
        expect(launchedUris[0].queryParameters['subject'], startsWith('Help Request'));
        expect(launchedUris[1].scheme, 'mailto');
        expect(launchedUris[1].queryParameters['subject'], startsWith('Bug Report'));
        expect(launchedUris[2].scheme, 'mailto');
        expect(launchedUris[2].queryParameters['subject'], startsWith('Suggestion'));
        expect(
          launchedUris[3].toString(),
          HelpCenterScreen.defaultPlayStoreUrl,
        );
      },
    );

    testWidgets('shows fallback snackbar with email when no mail app can open', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HelpCenterScreen(
            uriLauncher: (_) async => false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Report a Bug'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(HelpCenterScreen.defaultSupportEmail),
        findsWidgets,
      );
      expect(find.text('Copy'), findsWidgets);
    });
  });

  group('WebLoginInstructionsCard widget', () {
    testWidgets(
      'displays confidentcreator.app instructions and dismissible error on compact screens',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var dismissed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const Expanded(child: SizedBox.expand()),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 2, 18, 16),
                    child: WebLoginInstructionsCard(
                      webPortalUrl: 'https://confidentcreator.app',
                      errorMessage: 'Invalid QR code. Please try again.',
                      onDismissError: () => dismissed = true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('How to access Web Login'), findsOneWidget);
        expect(find.text('confidentcreator.app'), findsOneWidget);
        expect(
          find.textContaining('Visit confidentcreator.app'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Click "Web Login" and choose the "QR Login" tab.'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Point your camera at the QR code'),
          findsOneWidget,
        );
        expect(
          find.text('Invalid QR code. Please try again.'),
          findsOneWidget,
        );

        await tester.tap(find.byIcon(Icons.close));
        await tester.pump();
        expect(dismissed, isTrue);

        await tester.tap(find.text('confidentcreator.app'));
        await tester.pumpAndSettle();
        expect(
          find.text('Copied confidentcreator.app to clipboard'),
          findsOneWidget,
        );
      },
    );
  });
}
