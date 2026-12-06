/// The updater's new plumbing, without a phone or a network:
///
/// * the asset links it asks first (no API quota), and the version-pinned APK
///   link a download uses so a resume can never splice two releases together;
/// * the one classifier that tells a spent GitHub rate limit from a real
///   outage — the difference the old dialog got wrong by blaming the network;
/// * the version/build comparison that decides whether an update is offered.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ifallmusic/core/services/update_service.dart';

void main() {
  group('asset links', () {
    test('the manifest and APK come from the latest release, no API', () {
      expect(
        UpdateService.manifestUrl,
        'https://github.com/ifallertzia/ifallmusic/releases/latest/download/'
        'latest.json',
      );
      expect(
        UpdateService.apkUrl,
        'https://github.com/ifallertzia/ifallmusic/releases/latest/download/'
        'app-release.apk',
      );
      expect(
        UpdateService.releasePageUrl,
        'https://github.com/ifallertzia/ifallmusic/releases/latest',
      );
    });

    test('a download is pinned to its release, so a resume is safe', () {
      expect(
        UpdateService.apkUrlFor('2.15.0'),
        'https://github.com/ifallertzia/ifallmusic/releases/download/'
        'v2.15.0/app-release.apk',
      );
      // Tolerates a leading v, because the release tag has one.
      expect(
        UpdateService.apkUrlFor('v2.15.0'),
        UpdateService.apkUrlFor('2.15.0'),
      );
      // And the pinned link is not the moving `latest` alias — that is the
      // whole point: its bytes cannot change under a partial download.
      expect(UpdateService.apkUrlFor('2.15.0'), isNot(UpdateService.apkUrl));
      expect(
        UpdateService.apkUrlFor('2.15.0'),
        contains('/releases/download/'),
      );
    });
  });

  group('rate limit vs outage', () {
    test('429 is always a rate limit', () {
      expect(
        UpdateService.isRateLimitedStatus(status: 429, body: ''),
        isTrue,
      );
    });

    test('403 with the budget spent is a rate limit', () {
      expect(
        UpdateService.isRateLimitedStatus(
          status: 403,
          remainingHeader: '0',
          body: '{"message":"API rate limit exceeded"}',
        ),
        isTrue,
      );
      // Some intermediaries drop the header; the body still says it.
      expect(
        UpdateService.isRateLimitedStatus(
          status: 403,
          body: 'API rate limit exceeded for 49.36.x.x',
        ),
        isTrue,
      );
    });

    test('403 with budget left, and every other status, are not', () {
      expect(
        UpdateService.isRateLimitedStatus(
          status: 403,
          remainingHeader: '42',
          body: 'Forbidden',
        ),
        isFalse,
      );
      expect(
        UpdateService.isRateLimitedStatus(
          status: 500,
          remainingHeader: '0',
          body: 'rate limit',
        ),
        isFalse,
      );
      expect(
        UpdateService.isRateLimitedStatus(status: 200, body: ''),
        isFalse,
      );
      expect(
        UpdateService.isRateLimitedStatus(
          status: 404,
          body: 'Not Found',
        ),
        isFalse,
      );
    });
  });

  group('what the alert is told', () {
    test('the latest label carries the build when the manifest had one', () {
      const UpdateInfo info = UpdateInfo(
        currentVersion: '2.14.0',
        currentBuildNumber: 72,
        latestVersion: '2.15.0',
        latestBuildNumber: 74,
        buildNumberFromManifest: true,
      );
      expect(info.latestLabel, '2.15.0 (build 74)');
      expect(info.currentLabel, '2.14.0 (build 72)');
      expect(info.hasUpdate, isTrue);
    });

    test('the size line is megabytes, or empty when unknown', () {
      const UpdateInfo known = UpdateInfo(
        currentVersion: '2.14.0',
        latestVersion: '2.15.0',
        sizeBytes: 70511760,
      );
      expect(known.sizeLabel, '67.2 MB');
      const UpdateInfo unknown = UpdateInfo(
        currentVersion: '2.14.0',
        latestVersion: '2.15.0',
      );
      expect(unknown.sizeLabel, isEmpty);
    });

    test('a failure carries its kind, so the dialog can name it', () {
      const UpdateFailure limited = UpdateFailure(
        kind: UpdateFailureKind.rateLimited,
        detail: 'GitHub API rate limit',
      );
      expect(limited.kind, UpdateFailureKind.rateLimited);
      expect(limited.detail, isNotNull);
    });
  });
}
