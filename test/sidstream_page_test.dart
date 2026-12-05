import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifallmusic/config/sidstream.dart';
import 'package:ifallmusic/core/services/sidstream_download_service.dart';
import 'package:ifallmusic/core/theme/sidify_theme.dart';
import 'package:ifallmusic/ui/movies/sidstream_page.dart';

/// A downloader that never touches the network: it reports one progress tick
/// and then waits on [gate], so a test decides when (and how) the download
/// ends.
class _FakeDownloader extends SidStreamDownloadService {
  _FakeDownloader()
      : super(
          client: MockClient((http.Request _) async => http.Response('', 200)),
        );

  final Completer<String> gate = Completer<String>();
  int downloads = 0;
  int installs = 0;
  int cancels = 0;

  @override
  Future<String> download({
    void Function(int received, int total)? onProgress,
  }) {
    downloads++;
    onProgress?.call(1024 * 1024, 4 * 1024 * 1024);
    return gate.future;
  }

  @override
  Future<bool> install(String path) async {
    installs++;
    return true;
  }

  @override
  void cancel() => cancels++;
}

Widget _app(SidStreamDownloadService downloader) => MaterialApp(
      theme: SidifyTheme.build(Brightness.dark),
      home: SidStreamPage(downloader: downloader),
    );

void main() {
  group('SidStream page', () {
    testWidgets('says where movies went, shows the screens, offers a download',
        (WidgetTester tester) async {
      // A tall window, so the list builds all three (tall) screenshots
      // instead of only the ones that fit a phone viewport.
      tester.view.physicalSize = const Size(1200, 4200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_app(_FakeDownloader()));
      await tester.pump();

      expect(
        find.text(
          'Now movies and TV shows are at another app — SidStream. '
          'Download from here and enjoy.',
        ),
        findsOneWidget,
      );
      expect(find.text('Download SidStream'), findsOneWidget);
      // One picture per bundled SidStream screen.
      expect(find.byType(Image), findsNWidgets(SidStream.screenshots.length));
      for (final String shot in SidStream.screenshots) {
        expect(
          find.byWidgetPredicate(
            (Widget w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage).assetName == shot,
          ),
          findsOneWidget,
        );
      }
    });

    testWidgets('the download button downloads, then offers Install',
        (WidgetTester tester) async {
      final _FakeDownloader fake = _FakeDownloader();
      await tester.pumpWidget(_app(fake));
      await tester.pump();

      await tester.tap(find.text('Download SidStream'));
      await tester.pump();

      expect(fake.downloads, 1);
      expect(find.text('Downloading… 1.0 MB of 4.0 MB'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(
        tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        ).value,
        closeTo(0.25, 0.001),
      );

      fake.gate.complete('/tmp/SidStream.apk');
      await tester.pump();
      await tester.pump();

      expect(find.text('Install SidStream'), findsOneWidget);
      // The installer is opened as soon as the APK is on the phone.
      expect(fake.installs, 1);
    });

    testWidgets('a failed download can be retried or opened in the browser',
        (WidgetTester tester) async {
      final _FakeDownloader fake = _FakeDownloader();
      await tester.pumpWidget(_app(fake));
      await tester.pump();

      await tester.tap(find.text('Download SidStream'));
      await tester.pump();
      fake.gate.completeError(Exception('connection dropped'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Try again'), findsOneWidget);
      expect(
        find.text('The download did not finish. Check your connection and try '
            'again.'),
        findsOneWidget,
      );
      expect(find.text('Download in your browser instead'), findsOneWidget);
      expect(fake.installs, 0);
    });

    testWidgets('cancelling puts the download button back',
        (WidgetTester tester) async {
      final _FakeDownloader fake = _FakeDownloader();
      await tester.pumpWidget(_app(fake));
      await tester.pump();

      await tester.tap(find.text('Download SidStream'));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pump();

      expect(fake.cancels, 1);
      expect(find.text('Cancel'), findsOneWidget);

      // The real downloader errors its stream when cancelled; the page reads
      // that as "cancelled", not as a failure, and goes back to idle.
      fake.gate.completeError(Exception('cancelled'));
      await tester.pump();

      expect(find.text('Download SidStream'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });
  });
}
