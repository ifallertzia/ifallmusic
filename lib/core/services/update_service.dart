import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../config/foss_build.dart';

/// Everything the in-app updater needs: version + build-number compare against
/// GitHub Releases, in-app APK download with progress, and hand-off to the
/// system installer.
///
/// Two things decide whether an update is offered:
///   1. the semantic version (`2.4.0`), and
///   2. the build number (`+13`) — pubspec's `+N`, which Android uses as
///      `versionCode`.
///
/// Comparing the build number too matters because a release can be rebuilt
/// with the same `x.y.z` and a higher versionCode. Reading only the tag would
/// miss it, and Android would still accept the new APK as an update.
///
/// **The check does not start at the API.** `releases/latest/download/<asset>`
/// is a plain asset link: GitHub answers it with a 302 to the file and spends
/// no API quota on it. That matters on Indian mobile data, where thousands of
/// phones share one carrier NAT address and the unauthenticated
/// `api.github.com` budget of 60 requests an hour is gone within minutes. The
/// old check only knew the API, so a 403 there read as "no answer" and the app
/// told the listener the update server could not be reached while a perfectly
/// good update sat behind a link that would have answered instantly.
class UpdateService {
  /// The canonical release repository.
  static const String releaseRepo = 'ifallertzia/ifallmusic';

  /// Kept as a list because the API stage walks it; one repo today.
  static const List<String> releaseRepos = <String>[releaseRepo];

  /// Canonical APK asset name. `build.yml` always uploads the APK under this
  /// exact name so the updater can find it without guessing.
  static const String _apkAssetName = 'app-release.apk';

  /// Machine-readable version manifest published alongside the APK.
  static const String _manifestAssetName = 'latest.json';

  /// The stable asset links — no API quota, no JSON envelope, just the files.
  static String get manifestUrl => 'https://github.com/$releaseRepo'
      '/releases/latest/download/$_manifestAssetName';
  static String get apkUrl => 'https://github.com/$releaseRepo'
      '/releases/latest/download/$_apkAssetName';

  /// The APK link **for one release**, which is immutable: `.../download/
  /// v2.15.0/app-release.apk` always serves that build's bytes.
  ///
  /// Downloads use this rather than the `latest` alias on purpose. A resumed
  /// download is only safe against a URL whose content cannot change — the
  /// alias starts serving the next release the moment it is published, and
  /// stitching new bytes onto an old partial would produce an APK Android
  /// refuses to install.
  static String apkUrlFor(String version) => 'https://github.com/$releaseRepo'
      '/releases/download/v${_stripV(version)}/$_apkAssetName';

  /// The page a listener can always open in a browser, whatever this build can
  /// or cannot reach: the release is right there, APK included.
  static String get releasePageUrl =>
      'https://github.com/$releaseRepo/releases/latest';

  /// The most recent failure, for the dialog to explain — a rate limit reads
  /// very differently from a dead connection, and guessing which one it was is
  /// how the old dialog ended up blaming the listener's network.
  UpdateFailure? lastFailure;

  final http.Client _client = http.Client();

  PackageInfo? _packageInfo;

  Future<PackageInfo> _info() async {
    _packageInfo ??= await PackageInfo.fromPlatform();
    return _packageInfo!;
  }

  Future<String> currentVersion() async => (await _info()).version;

  /// Android `versionCode`, i.e. pubspec's `+N`. Zero when unavailable.
  Future<int> currentBuildNumber() async =>
      int.tryParse((await _info()).buildNumber) ?? 0;

  /// Returns null when the update really cannot be checked; [lastFailure] then
  /// says why. F-Droid builds never query GitHub (the store updates the app).
  ///
  /// Two stages, cheapest first:
  ///
  /// 1. **The asset links.** `latest.json` + `app-release.apk` under
  ///    `releases/latest/download/` — a redirect straight to the file, no API
  ///    quota, and enough on its own to answer "is there a newer build, and
  ///    where is it". Only the release notes are missing at this point.
  /// 2. **The API**, for the notes, the tag and the file list — and only when
  ///    stage 1 was silent. A 403/429 there is a rate limit, not a broken
  ///    connection, and is reported as such: the download link from stage 1
  ///    still works, so the update is still offered.
  Future<UpdateInfo?> check() async {
    if (!FossBuild.githubUpdaterEnabled) return null;
    lastFailure = null;
    _manifestAnsweredUnreadable = false;
    final PackageInfo info = await _info();
    final String current = info.version;
    final int currentBuild = int.tryParse(info.buildNumber) ?? 0;

    // ---- stage 1: the asset links (no API quota) -------------------------
    // What stage 1 made of the release's file, when it got that far: an
    // answer that names the problem (404, throttling, a portal page) is the
    // alert's sentence, and is remembered before stage 2 gets a turn.
    _Probe? probe;
    final _Manifest? manifest = await _readManifest(manifestUrl);
    final String? apk = manifest == null ? null : apkUrlFor(manifest.version);
    if (manifest != null && apk != null) {
      // Probe the exact file the dialog would download, so the size shown in
      // the alert is always that link's size.
      probe = await _probeAsset(apk);
      if (!probe.reachable && probe.kind != null) {
        lastFailure = UpdateFailure(
          kind: probe.kind!,
          detail: probe.detail,
        );
      }
      if (probe.reachable) {
        // The notes come from the API when it has any budget left to give,
        // and the alert is perfectly readable without them — so this lookup
        // records no failure of its own.
        final _Release? release = await _readReleaseApi(recordFailure: false);
        return UpdateInfo(
          currentVersion: current,
          currentBuildNumber: currentBuild,
          latestVersion: manifest.version,
          latestBuildNumber: manifest.build,
          apkUrl: apk,
          notes: release?.notes ?? '',
          sizeBytes: probe.size,
          releaseUrl: release?.htmlUrl ?? releasePageUrl,
          buildNumberFromManifest: true,
        );
      }
    }

    // ---- stage 2: the API (notes + a second opinion) ----------------------
    final _Release? release = await _readReleaseApi();
    if (release != null &&
        lastFailure?.kind == UpdateFailureKind.rateLimited) {
      // Only one reason can be superseded, and only by the thing stage 2
      // exists to rule out: stage 1 called *its own link* throttled, and the
      // API answered, so the throttling was momentary — not a verdict. A 404
      // or a portal page stands: the API knowing the release exists does not
      // put the file back.
      lastFailure = null;
    }
    if (release != null && release.tag.isNotEmpty) {
      final String? apiApk =
          _findAssetUrl(release.json, _apkAssetName, '.apk');
      final String version = manifest?.version ?? _stripV(release.tag);
      return UpdateInfo(
        currentVersion: current,
        currentBuildNumber: currentBuild,
        latestVersion: version,
        latestBuildNumber: manifest?.build ?? release.buildFromManifest,
        // A URL from the API is the release's own asset, i.e. pinned already.
        apkUrl: apiApk ?? apkUrlFor(version),
        notes: release.notes,
        sizeBytes: _findApkSize(release.json) ?? release.size,
        releaseUrl: release.htmlUrl,
        buildNumberFromManifest: manifest != null,
      );
    }

    // Nothing usable came back. A manifest that would not parse is worth
    // naming as a bad release; otherwise the reason already recorded (a rate
    // limit, a portal page, no answer) stands, and a blank slate means no
    // answer at all.
    if (lastFailure == null && _manifestAnsweredUnreadable) {
      lastFailure = UpdateFailure(
        kind: UpdateFailureKind.releaseIncomplete,
        detail: probe?.detail ?? 'latest.json could not be read',
      );
    }
    lastFailure ??= const UpdateFailure(
      kind: UpdateFailureKind.unreachable,
      detail: 'No answer from GitHub',
    );
    return null;
  }

  static bool _isReleaseManifest(String? url) =>
      url != null && url.endsWith('/$_manifestAssetName');

  /// Asks the API for the latest release, separating a rate limit from a real
  /// outage. Never throws.
  ///
  /// [recordFailure] is false on the notes-only lookup after a successful
  /// asset check: there, a spent API budget costs the release notes and
  /// nothing else, so it must not be remembered as "the check failed".
  Future<_Release?> _readReleaseApi({bool recordFailure = true}) async {
    for (final String repo in releaseRepos) {
      try {
        final http.Response res = await _client
            .get(
              Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
              headers: const <String, String>{
                'Accept': 'application/vnd.github+json',
              },
            )
            .timeout(const Duration(seconds: 12));

        if (_isRateLimited(res)) {
          // The unauthenticated budget is per IP and the carrier's NAT spends
          // it for everyone behind it — the common case on mobile data, not an
          // outage, and the asset links above keep working regardless.
          if (recordFailure) {
            lastFailure = const UpdateFailure(
              kind: UpdateFailureKind.rateLimited,
              detail: 'GitHub API rate limit',
            );
          }
          continue;
        }
        if (res.statusCode != 200) continue;

        final Map<String, dynamic> json =
            jsonDecode(res.body) as Map<String, dynamic>;
        final String tag = (json['tag_name'] as String? ?? '').trim();
        if (tag.isEmpty) continue;

        final _Manifest? manifest =
            await _readManifest(_findAssetUrl(json, _manifestAssetName, null));
        return _Release(
          tag: tag,
          json: json,
          notes: json['body'] as String? ?? '',
          htmlUrl: json['html_url'] as String?,
          buildFromManifest: manifest?.build,
          size: _findApkSize(json),
        );
      } catch (e) {
        debugPrint('update check ($repo) failed: $e');
        if (recordFailure) {
          lastFailure = UpdateFailure(
            kind: UpdateFailureKind.unreachable,
            detail: '$e',
          );
        }
      }
    }
    return null;
  }

  /// The one place a rate limit is recognised, so the check and its tests
  /// agree on what one is.
  ///
  /// GitHub answers an exhausted unauthenticated budget with **403** (and a
  /// `x-ratelimit-remaining: 0` header), never only with 429; a plain 403 with
  /// budget left is some other refusal and must not be called a rate limit.
  static bool isRateLimitedStatus({
    required int status,
    String? remainingHeader,
    String? body,
  }) {
    if (status == 429) return true;
    if (status != 403) return false;
    return remainingHeader == '0' ||
        (body ?? '').toLowerCase().contains('rate limit');
  }

  static bool _isRateLimited(http.Response res) => isRateLimitedStatus(
        status: res.statusCode,
        remainingHeader: res.headers['x-ratelimit-remaining'],
        body: res.body,
      );

  /// Confirms the APK asset link really serves the APK, and how big it is.
  ///
  /// A one-byte ranged GET, not a HEAD: GitHub answers HEAD on these links
  /// with no `Content-Length`, which would leave the alert unable to show a
  /// size, and the request costs a single byte either way.
  ///
  /// A 200 is not taken at face value. On mobile data an ISP's captive portal
  /// will happily answer any request with `200 text/html`, and an HTML page
  /// masquerading as an APK would send the listener into a download that ends
  /// in "app not installed". Only a non-markup body counts.
  Future<_Probe> _probeAsset(String url) async {
    try {
      final http.Request req = http.Request('GET', Uri.parse(url))
        ..headers['Range'] = 'bytes=0-0';
      final http.StreamedResponse res =
          await _client.send(req).timeout(const Duration(seconds: 12));
      final int status = res.statusCode;
      final String type = (res.headers['content-type'] ?? '').toLowerCase();

      if (status == 206 || status == 200) {
        // Never read the body. A 206 holds one byte, but a 200 means the
        // range was ignored somewhere along the redirect and the body is the
        // whole APK — draining it to measure a file would spend 70 MB of
        // someone's data on a question the headers already answered. The
        // headers are in hand, so the connection is simply closed.
        await _dropBody(res);
        if (type.contains('text/html') ||
            type.contains('text/xml') ||
            type.contains('application/json')) {
          // Something in the middle, not GitHub: a portal page or a proxy's
          // error body. Nothing can be downloaded through it.
          return _Probe.fail(
            UpdateFailureKind.unreachable,
            'The network answered with a page instead of the file',
          );
        }
        final String? range = res.headers['content-range'];
        final int? total = range == null
            ? res.contentLength
            : int.tryParse(range.split('/').last.trim());
        return _Probe.ok(total);
      }
      await _dropBody(res);
      if (isRateLimitedStatus(status: status)) {
        return _Probe.fail(
          UpdateFailureKind.rateLimited,
          'Asset link throttled',
        );
      }
      if (status == 404 || status == 410) {
        // The manifest names a release whose file is not there.
        return _Probe.fail(
          UpdateFailureKind.releaseIncomplete,
          'Asset link answered HTTP $status',
        );
      }
      // A server error or a proxy failure: indeterminate, not a verdict.
      return _Probe.fail(null, 'Asset link answered HTTP $status');
    } catch (e) {
      return _Probe.fail(null, '$e');
    }
  }

  /// Closes a response body without reading it, for the checks that only need
  /// headers — the point of them being that they cost no data.
  static Future<void> _dropBody(http.StreamedResponse res) async {
    try {
      await res.stream.listen(null).cancel();
    } catch (_) {
      // Already closed is the state we wanted.
    }
  }

  /// Set by [_readManifest] when `latest.json` answered 200 with something
  /// that was not a manifest — the difference between a release whose manifest
  /// is unreadable and a network that never got there.
  bool _manifestAnsweredUnreadable = false;

  Future<_Manifest?> _readManifest(String? url) async {
    if (url == null || url.isEmpty) return null;
    try {
      final http.Response res = await _client
          .get(Uri.parse(url), headers: const <String, String>{
            'Accept': 'application/json',
          })
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final Map<String, dynamic> json =
          jsonDecode(res.body) as Map<String, dynamic>;
      final String version = (json['version'] as String? ?? '').trim();
      if (version.isEmpty) {
        if (_isReleaseManifest(url)) _manifestAnsweredUnreadable = true;
        return null;
      }
      final Object? build = json['build'];
      return _Manifest(
        version: version,
        build: build is int ? build : int.tryParse('$build'),
      );
    } catch (e) {
      debugPrint('latest.json read failed: $e');
      // A body that is not even JSON from the release link is a bad manifest;
      // a timeout or socket error is not.
      if (_isReleaseManifest(url) && e is FormatException) {
        _manifestAnsweredUnreadable = true;
      }
      return null;
    }
  }

  /// Exact-name match first, then any asset ending in [suffixFallback].
  String? _findAssetUrl(
    Map<String, dynamic> json,
    String exactName,
    String? suffixFallback,
  ) {
    final Object? assets = json['assets'];
    if (assets is! List) return null;

    String? fallback;
    for (final Object? a in assets) {
      if (a is! Map) continue;
      final String name = (a['name'] as String? ?? '').toLowerCase();
      final String url = a['browser_download_url'] as String? ?? '';
      if (url.isEmpty) continue;
      if (name == exactName) return url;
      if (suffixFallback != null && name.endsWith(suffixFallback)) {
        fallback ??= url;
      }
    }
    return fallback;
  }

  int? _findApkSize(Map<String, dynamic> json) {
    final Object? assets = json['assets'];
    if (assets is! List) return null;
    for (final Object? a in assets) {
      if (a is! Map) continue;
      final String name = (a['name'] as String? ?? '').toLowerCase();
      if (name == _apkAssetName || name.endsWith('.apk')) {
        final Object? size = a['size'];
        if (size is int) return size;
      }
    }
    return null;
  }

  static String _stripV(String tag) =>
      tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag;

  /// Downloads the APK into app storage and streams progress back.
  /// Returns the saved file path.
  ///
  /// Three things the old downloader did not do, each of which a phone on a
  /// 70 MB file over mobile data needs:
  ///
  /// * **Reuses a finished download.** If the same URL already produced a
  ///   complete APK, it is returned at once — a retry after the installer was
  ///   backed out of must not pull 70 MB again.
  /// * **Resumes a partial one** with an HTTP `Range`, and only restarts from
  ///   zero when the range is refused. A drop at 60 MB costs the last few MB,
  ///   not the whole file. Every file is tagged with the URL it came from, so
  ///   a partial from one release is never resumed into another; that is why
  ///   the caller's URL is the version-pinned one ([apkUrlFor]), whose bytes
  ///   cannot change.
  /// * **Never hands Android a truncated file.** The download goes to
  ///   `*.part` and is renamed only after the byte count adds up, so a
  ///   half-written APK can never reach the installer.
  Future<String> downloadApk(
    String url, {
    void Function(double fraction, int receivedBytes)? onProgress,
  }) async {
    if (!FossBuild.githubUpdaterEnabled) {
      throw StateError('GitHub APK updates are disabled in the F-Droid build');
    }
    final Directory dir = await _downloadDir();
    final File file = File('${dir.path}/ifallmusic-update.apk');
    final File partial = File('${file.path}.part');
    // Which URL each of those two belongs to. Without it a finished APK from
    // an older release would be handed back as this one, and a partial from an
    // older release would be resumed into a file that is two builds spliced
    // together — an APK Android cannot install.
    final File doneTag = File('${file.path}.url');
    final File partTag = File('${partial.path}.url');

    // The same release, already on disk in full: hand the path straight back.
    // Re-opening the installer is the caller's step, not this one's.
    if (await file.exists() &&
        await file.length() > 0 &&
        await _tagMatches(doneTag, url)) {
      return file.path;
    }
    await _deleteQuietly(file);
    await _deleteQuietly(doneTag);

    // Bytes received by an attempt that fails stay in the partial, tagged with
    // this URL: a retry resumes from them, which on a metered connection is
    // the difference between a few MB and the whole 70.
    int startAt = 0;
    if (await partial.exists() && await _tagMatches(partTag, url)) {
      startAt = await partial.length();
      if (startAt < 0) startAt = 0;
    } else {
      await _deleteQuietly(partial);
      await _deleteQuietly(partTag);
    }
    await _writeTag(partTag, url);

    final http.StreamedResponse response =
        await _sendRange(url, startAt > 0 ? startAt : null);
    final bool resuming = startAt > 0 && response.statusCode == 206;
    if (response.statusCode == 416 && startAt > 0) {
      // The server says there is nothing past `startAt` — the partial file
      // already held every byte and the process died before the rename.
      // (A range starting at the file's own size is unsatisfiable.)
      await response.stream.drain<void>();
      final String? range = response.headers['content-range'];
      final int? total = range == null
          ? null
          : int.tryParse(range.split('/').last.trim());
      if (total != null && total == startAt) {
        await _deleteQuietly(file);
        await partial.rename(file.path);
        await _deleteQuietly(partTag);
        await _writeTag(doneTag, url);
        return file.path;
      }
      // Anything else means the partial no longer matches the file: start
      // clean rather than resume onto bytes that do not belong.
      await _deleteQuietly(partial);
      await _deleteQuietly(partTag);
      throw const HttpException('Partial download did not match — restarted');
    }
    if (!resuming && response.statusCode != 200) {
      await response.stream.drain<void>();
      throw HttpException('Download failed: HTTP ${response.statusCode}');
    }
    final int already = resuming ? startAt : 0;
    final int total = (response.contentLength ?? 0) + already;
    if (total > 0 && onProgress != null) {
      // A resumed download starts the bar where its bytes already are.
      onProgress((already / total).clamp(0.0, 1.0), already);
    }

    final IOSink sink = partial.openWrite(
      mode: resuming ? FileMode.append : FileMode.write,
    );
    int received = already;
    try {
      await response.stream
          // A stalled socket is not a slow connection: if not one byte
          // arrives for this long, give up and keep what has arrived, so a
          // retry resumes instead of hanging on a dead connection.
          .timeout(const Duration(seconds: 45))
          .map((List<int> chunk) {
            received += chunk.length;
            if (total > 0 && onProgress != null) {
              onProgress((received / total).clamp(0.0, 1.0), received);
            }
            return chunk;
          })
          .pipe(sink);
    } catch (_) {
      // pipe() closes the sink on error; make sure nothing half-written is
      // left behind to be mistaken for an installer.
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }

    if (total > 0 && received < total) {
      throw HttpException('Download ended early ($received of $total bytes)');
    }
    // Put it where the installer and the reuse check expect it. The sink is
    // closed by `pipe()` before it completes, so the rename is of a
    // finished file.
    await _deleteQuietly(file);
    await partial.rename(file.path);
    await _deleteQuietly(partTag);
    await _writeTag(doneTag, url);
    return file.path;
  }

  static Future<bool> _tagMatches(File tag, String url) async {
    try {
      if (!await tag.exists()) return false;
      return (await tag.readAsString()).trim() == url;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _writeTag(File tag, String url) async {
    try {
      await tag.writeAsString(url, flush: true);
    } catch (_) {
      // A tag that cannot be written only costs a re-download next time.
    }
  }

  static Future<void> _deleteQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {
      // A file that will not delete is not worth failing an update over; the
      // next run overwrites it.
    }
  }

  Future<http.StreamedResponse> _sendRange(String url, int? from) async {
    final http.Request request = http.Request('GET', Uri.parse(url));
    if (from != null) {
      // Byte index of the first missing byte, so the server sends the rest.
      request.headers['Range'] = 'bytes=$from-';
    }
    return _client.send(request);
  }

  Future<Directory> _downloadDir() async {
    try {
      final Directory? external = await getExternalStorageDirectory();
      if (external != null) return external;
    } catch (_) {}
    return getTemporaryDirectory();
  }

  /// Hands the downloaded APK to the Android package installer.
  Future<void> install(String path) async {
    if (!FossBuild.githubUpdaterEnabled) {
      throw StateError('GitHub APK updates are disabled in the F-Droid build');
    }
    await OpenFilex.open(
      path,
      type: 'application/vnd.android.package-archive',
    );
  }

  void dispose() => _client.close();

  /// Semantic version compare — true when [latest] is newer than [current].
  static bool isNewer(String current, String latest) {
    final List<int> a = _parse(current);
    final List<int> b = _parse(latest);
    for (int i = 0; i < 3; i++) {
      if (b[i] > a[i]) return true;
      if (b[i] < a[i]) return false;
    }
    return false;
  }

  /// Version first, build number second. Used when the release publishes a
  /// `latest.json` manifest, or when two releases share the same `x.y.z`.
  ///
  /// A null [latestBuild] means "unknown", so the build number is not compared
  /// and the decision falls back to the semantic version alone.
  static bool isNewerBuild(
    String currentVersion,
    int currentBuild,
    String latestVersion,
    int? latestBuild,
  ) {
    if (isNewer(currentVersion, latestVersion)) return true;
    if (_parse(currentVersion).join('.') != _parse(latestVersion).join('.')) {
      return false; // latest is strictly older
    }
    if (latestBuild == null) return false;
    return latestBuild > currentBuild;
  }

  static List<int> _parse(String v) {
    final List<int> out = <int>[0, 0, 0];
    final List<String> parts = v.split('+').first.split('.');
    for (int i = 0; i < 3 && i < parts.length; i++) {
      out[i] = int.tryParse(parts[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    }
    return out;
  }
}

class _Manifest {
  const _Manifest({required this.version, this.build});

  final String version;
  final int? build;
}

/// The API's answer, unpacked just enough for [UpdateService.check].
class _Release {
  const _Release({
    required this.tag,
    required this.json,
    required this.notes,
    required this.htmlUrl,
    required this.size,
    this.buildFromManifest,
  });

  final String tag;
  final Map<String, dynamic> json;
  final String notes;
  final String? htmlUrl;
  final int? size;

  /// The build number from the release's own `latest.json`, when it has one.
  final int? buildFromManifest;
}

/// What a HEAD at the APK link said.
class _Probe {
  const _Probe._({
    required this.reachable,
    required this.size,
    this.detail,
    this.kind,
  });

  const _Probe.ok(int? size) : this._(reachable: true, size: size);

  /// [kind] is set when the answer says *why* the file did not come down —
  /// a missing asset or a spent budget are different sentences in the alert.
  /// Null leaves the verdict to the API stage.
  const _Probe.fail(UpdateFailureKind? kind, String detail)
      : this._(reachable: false, size: null, detail: detail, kind: kind);

  final bool reachable;
  final int? size;
  final String? detail;
  final UpdateFailureKind? kind;
}

enum UpdateFailureKind {
  /// GitHub's API rate limit — the carrier's shared IP has spent it. Not the
  /// listener's fault, and the download links still work.
  rateLimited,

  /// The manifest is there but the APK it names is not: a bad release.
  releaseIncomplete,

  /// Nothing answered at all.
  unreachable,
}

/// Why the update check could not finish, for the alert to say out loud.
class UpdateFailure {
  const UpdateFailure({required this.kind, this.detail});

  final UpdateFailureKind kind;
  final String? detail;
}

class UpdateInfo {
  const UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    this.currentBuildNumber = 0,
    this.latestBuildNumber,
    this.apkUrl,
    this.notes = '',
    this.sizeBytes,
    this.releaseUrl,
    this.buildNumberFromManifest = false,
  });

  final String currentVersion;
  final String latestVersion;
  final int currentBuildNumber;
  final int? latestBuildNumber;
  final String? apkUrl;
  final String notes;
  final int? sizeBytes;
  final String? releaseUrl;

  /// True when the build number came from `latest.json` rather than being
  /// unknown. Drives whether the build number is shown as authoritative.
  final bool buildNumberFromManifest;

  bool get hasUpdate => UpdateService.isNewerBuild(
        currentVersion,
        currentBuildNumber,
        latestVersion,
        latestBuildNumber,
      );

  bool get downloadable => apkUrl != null && apkUrl!.isNotEmpty;

  /// `2.3.6 (build 12)` — what the dialog shows, so a rebuild of the same
  /// version is still visibly a different APK.
  String get currentLabel => currentBuildNumber > 0
      ? '$currentVersion (build $currentBuildNumber)'
      : currentVersion;

  String get latestLabel {
    final int? b = latestBuildNumber;
    if (b == null || b <= 0) return latestVersion;
    return '$latestVersion (build $b)';
  }

  String get sizeLabel {
    final int? s = sizeBytes;
    if (s == null || s <= 0) return '';
    final double mb = s / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}
