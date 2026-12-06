import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifallmusic/core/services/settings_service.dart';
import 'package:ifallmusic/core/services/update_service.dart';
import 'package:ifallmusic/core/theme/sidify_theme.dart';
import 'package:ifallmusic/ui/settings/update_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The alert reads the app's glass setting, so the test mounts it inside the
/// same provider the app does.
Future<void> _pumpHost(
  WidgetTester tester,
  void Function(BuildContext context) capture,
) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsService>(
      create: (_) => SettingsService(prefs),
      child: MaterialApp(
        theme: SidifyTheme.build(Brightness.dark),
        home: Builder(builder: (BuildContext c) {
          capture(c);
          return const Scaffold();
        }),
      ),
    ),
  );
}

void main() {
  testWidgets('automatic offer is the Software Update alert and does not stack',
      (WidgetTester tester) async {
    late BuildContext context;
    await _pumpHost(tester, (BuildContext c) => context = c);
    const UpdateInfo info = UpdateInfo(
      currentVersion: '2.10.0',
      latestVersion: '2.11.0',
      apkUrl: 'https://github.com/example/app/releases/download/v2/app.apk',
    );
    final Future<void> dialog = showUpdateDialog(context, info: info);
    await tester.pumpAndSettle();
    await showUpdateDialog(context, info: info);
    // The alert's own title, the app's name in the body, and the two rows.
    expect(find.text('Software Update'), findsOneWidget);
    expect(
      find.text('Sidify 2.11.0 is available to download.'),
      findsOneWidget,
    );
    expect(find.text('Download now'), findsOneWidget);
    expect(find.text('Remind me later'), findsOneWidget);
    await tester.tap(find.text('Remind me later'));
    await tester.pumpAndSettle();
    await dialog;
    expect(updateDialogOpen, isFalse);
  });

  testWidgets('release notes are shown as plain prose',
      (WidgetTester tester) async {
    late BuildContext context;
    await _pumpHost(tester, (BuildContext c) => context = c);
    const UpdateInfo info = UpdateInfo(
      currentVersion: '2.10.0',
      latestVersion: '2.11.0',
      notes: '## Highlights\n- **Faster** startup\n- New shelf',
    );
    final Future<void> dialog = showUpdateDialog(context, info: info);
    await tester.pumpAndSettle();
    expect(find.text("WHAT'S NEW"), findsOneWidget);
    expect(find.textContaining('Highlights'), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    await tester.tap(find.text('Remind me later'));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('a spent GitHub rate limit says so and offers the browser',
      (WidgetTester tester) async {
    late BuildContext context;
    await _pumpHost(tester, (BuildContext c) => context = c);

    // The state a carrier's shared IP produces: GitHub's budget is spent, so
    // the API refuses while the release page and its APK are perfectly fine.
    final Future<void> dialog = showUpdateDialogForTest(
      context,
      info: null,
      failure: const UpdateFailure(
        kind: UpdateFailureKind.rateLimited,
        detail: 'GitHub API rate limit',
      ),
    );
    await tester.pumpAndSettle();

    // It must not blame the listener's connection…
    expect(
      find.textContaining('limiting update checks on this network'),
      findsOneWidget,
    );
    expect(find.textContaining('Check the connection'), findsNothing);
    // …and the way out is right there, above the retry.
    expect(find.text('Download in browser'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('an unreachable GitHub still points at the release page',
      (WidgetTester tester) async {
    late BuildContext context;
    await _pumpHost(tester, (BuildContext c) => context = c);
    final Future<void> dialog = showUpdateDialogForTest(
      context,
      info: null,
      failure: const UpdateFailure(
        kind: UpdateFailureKind.unreachable,
        detail: 'No answer from GitHub',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not reach GitHub'), findsOneWidget);
    expect(find.text('Download in browser'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('a broken release names the missing APK',
      (WidgetTester tester) async {
    late BuildContext context;
    await _pumpHost(tester, (BuildContext c) => context = c);
    final Future<void> dialog = showUpdateDialogForTest(
      context,
      info: null,
      failure: const UpdateFailure(
        kind: UpdateFailureKind.releaseIncomplete,
        detail: 'Asset link answered HTTP 404',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('missing its APK'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('the offer still reads as before for a normal update',
      (WidgetTester tester) async {
    late BuildContext context;
    await _pumpHost(tester, (BuildContext c) => context = c);
    final Future<void> dialog = showUpdateDialogForTest(
      context,
      info: const UpdateInfo(
        currentVersion: '2.10.0',
        latestVersion: '2.11.0',
        apkUrl: 'https://github.com/example/app/releases/download/v2/app.apk',
      ),
      failure: null,
    );
    await tester.pumpAndSettle();
    expect(find.text('Download now'), findsOneWidget);
    await tester.tap(find.text('Remind me later'));
    await tester.pumpAndSettle();
    await dialog;
  });
}
