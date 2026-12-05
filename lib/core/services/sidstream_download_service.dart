import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../config/sidstream.dart';

/// Downloads the SidStream APK into app storage and hands it to Android's
/// package installer.
///
/// It is deliberately its own service rather than a second caller of
/// `UpdateService`: that one is gated on the F-Droid build and writes to this
/// app's own update file, and a half-downloaded SidStream must never be
/// mistaken for a Sidify update.
class SidStreamDownloadService {
  SidStreamDownloadService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  /// The APK already on disk from an earlier visit, if it is still there.
  static Future<String?> existing() async {
    try {
      final Directory dir = await _downloadDir();
      final File file = File('${dir.path}/${SidStream.apkFileName}');
      if (await file.exists() && await file.length() > 0) return file.path;
    } catch (_) {}
    return null;
  }

  /// Streams the APK to disk, reporting bytes as they land, and returns the
  /// saved file's path.
  ///
  /// The bytes land on a `.part` file that is only renamed once the last one
  /// is in, so an interrupted download can never be handed to the installer.
  Future<String> download({
    void Function(int received, int total)? onProgress,
  }) async {
    final Directory dir = await _downloadDir();
    final File part = File('${dir.path}/${SidStream.apkFileName}.part');
    final File done = File('${dir.path}/${SidStream.apkFileName}');

    final http.Request request =
        http.Request('GET', Uri.parse(SidStream.apkUrl));
    final http.StreamedResponse response = await _client.send(request);
    if (response.statusCode != 200) {
      throw HttpException('Download failed: HTTP ${response.statusCode}');
    }

    final int total = response.contentLength ?? 0;
    int received = 0;
    final IOSink sink = part.openWrite();
    try {
      await response.stream.map((List<int> chunk) {
        received += chunk.length;
        onProgress?.call(received, total);
        return chunk;
      }).pipe(sink);
    } catch (_) {
      await _deleteQuietly(part);
      rethrow;
    }

    if (await done.exists()) await done.delete();
    await part.rename(done.path);
    return done.path;
  }

  /// Aborts a download in flight: closing the client errors the stream, which
  /// unwinds [download]. The service cannot be reused afterwards.
  void cancel() => _client.close();

  /// Hands the downloaded APK to the Android package installer. Returns
  /// whether the installer was actually opened.
  Future<bool> install(String path) async {
    final OpenResult result = await OpenFilex.open(
      path,
      type: 'application/vnd.android.package-archive',
    );
    return result.type == ResultType.done;
  }

  static Future<Directory> _downloadDir() async {
    try {
      final Directory? external = await getExternalStorageDirectory();
      if (external != null) return external;
    } catch (_) {}
    return getTemporaryDirectory();
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
