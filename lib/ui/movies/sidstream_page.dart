import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/foss_build.dart';
import '../../config/sidstream.dart';
import '../../core/services/app_feedback.dart';
import '../../core/services/sidstream_download_service.dart';
import '../../core/theme/sidify_theme.dart';
import '../widgets/sidify_widgets.dart';

/// Movies & TV shows — the page the movie button on Home opens.
///
/// Movies left this app in 2.13. This page says so plainly, shows what the
/// app they moved to looks like, and downloads it: one tap on the button
/// pulls the latest SidStream APK and hands it to Android's installer.
class SidStreamPage extends StatefulWidget {
  const SidStreamPage({super.key, this.downloader});

  /// Injectable for tests. The app always uses the real one.
  final SidStreamDownloadService? downloader;

  @override
  State<SidStreamPage> createState() => _SidStreamPageState();
}

enum _Stage { idle, downloading, ready, failed }

class _SidStreamPageState extends State<SidStreamPage> {
  static const String _installerHint =
      'Android did not open the installer. Allow "Install unknown apps" for '
      'Sidify, then tap Install again.';

  _Stage _stage = _Stage.idle;
  SidStreamDownloadService? _service;
  String? _apkPath;
  int _received = 0;
  int _total = 0;
  bool _cancelled = false;
  String _error = '';

  bool get _ownsService => widget.downloader == null;

  /// SidStream is an Android APK: it is downloaded and installed in-app on
  /// Android, and everywhere else (iOS, desktop, the F-Droid build, which
  /// must not fetch APKs itself) the button hands the link to the browser.
  bool get _inAppDownload =>
      FossBuild.githubUpdaterEnabled &&
      defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_ownsService && _inAppDownload) unawaited(_restore());
  }

  @override
  void dispose() {
    // Leaving the page abandons a download in flight — the APK is only
    // useful if the listener is still here to install it.
    if (_ownsService && _stage == _Stage.downloading) _service?.cancel();
    super.dispose();
  }

  /// An APK from an earlier visit is still good: offer Install, not another
  /// 70 MB download.
  Future<void> _restore() async {
    final String? path = await SidStreamDownloadService.existing();
    if (!mounted || path == null || _stage != _Stage.idle) return;
    setState(() {
      _apkPath = path;
      _stage = _Stage.ready;
    });
  }

  Future<void> _start() async {
    if (_stage == _Stage.downloading) return;
    if (!_inAppDownload) {
      await _openLink();
      return;
    }
    final SidStreamDownloadService service =
        widget.downloader ?? SidStreamDownloadService();
    setState(() {
      _service = service;
      _stage = _Stage.downloading;
      _received = 0;
      _total = 0;
      _error = '';
      _cancelled = false;
    });
    try {
      final String path = await service.download(
        onProgress: (int received, int total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _apkPath = path;
        _stage = _Stage.ready;
      });
      await _install();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = _cancelled ? _Stage.idle : _Stage.failed;
        _error = 'The download did not finish. Check your connection and try '
            'again.';
      });
    }
  }

  void _cancel() {
    setState(() => _cancelled = true);
    _service?.cancel();
  }

  /// Hands the downloaded APK to Android's package installer — the system
  /// prompt is what actually installs it. Kept as its own step so the
  /// listener can re-open the installer if they backed out of the prompt.
  Future<void> _install() async {
    final String? path = _apkPath;
    if (path == null) return;
    final SidStreamDownloadService service = _service ??
        widget.downloader ??
        SidStreamDownloadService();
    try {
      final bool opened = await service.install(path);
      if (!mounted || opened) return;
      setState(() => _error = _installerHint);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = _installerHint);
    }
  }

  /// The same APK, through the browser — the way out when this build cannot
  /// install it itself.
  Future<void> _openLink() async {
    final Uri uri = Uri.parse(SidStream.apkUrl);
    bool opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened) {
      showAppNotice('Could not open the SidStream download link.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final SidifyTokens t = context.sidify;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: t.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text('Movies & TV shows', style: SidifyText.titleM(t.text)),
      ),
      body: Column(
        children: <Widget>[
          // The app's own button: the page is a recommendation for another
          // app, so its header is theirs, not a screen of ours.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
            child: _ComingFromHeader(t: t),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(top: 0, bottom: 28),
              physics: const BouncingScrollPhysics(),
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _intro(t),
                ),
                const SizedBox(height: 30),
                const SectionHeader(
                  title: 'Inside SidStream',
                  subtitle: 'A look at the app you are about to download',
                ),
                for (final String shot in SidStream.screenshots)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: _shot(shot),
                  ),
              ],
            ),
          ),
          _actions(t),
        ],
      ),
    );
  }

  Widget _intro(SidifyTokens t) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: t.raised,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: t.edge, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: t.brand,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.movie_creation_outlined,
                  size: 26,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Movies and TV shows have moved',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: t.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Now movies and TV shows are at another app — SidStream. '
            'Download from here and enjoy.',
            style: TextStyle(fontSize: 15, height: 1.45, color: t.text2),
          ),
        ],
      ),
    );
  }

  Widget _shot(String asset) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: 720 / 1600,
            child: Image.asset(asset, fit: BoxFit.cover),
          ),
        ),
      ),
    );
  }

  /// The pinned bottom bar: the download button, the live progress while it
  /// runs, and Install once the APK is on the phone.
  Widget _actions(SidifyTokens t) {
    final double inset = MediaQuery.paddingOf(context).bottom;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(16, 14, 16, 14 + inset),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.hairline, width: 0.5)),
      ),
      child: switch (_stage) {
        _Stage.idle => Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _button(
                t,
                label: _inAppDownload ? 'Download SidStream' : 'Get SidStream',
                icon: Icons.download_rounded,
                primary: true,
                onTap: _start,
              ),
              const SizedBox(height: 8),
              _hint(
                t,
                _inAppDownload
                    ? 'SidStream is a separate app — it installs next to '
                        'Sidify, not over it.'
                    : 'Opens the SidStream download in your browser.',
              ),
            ],
          ),
        _Stage.downloading => _progress(t),
        _Stage.ready => Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _button(
                t,
                label: 'Install SidStream',
                icon: Icons.install_mobile_rounded,
                primary: true,
                onTap: _install,
              ),
              const SizedBox(height: 8),
              _hint(
                t,
                _error.isNotEmpty
                    ? _error
                    : 'Downloaded. Android will ask you to confirm the '
                        'install.',
              ),
              TextButton(
                onPressed: _start,
                child: Text(
                  'Download again',
                  style: TextStyle(fontSize: 13, color: t.text2),
                ),
              ),
            ],
          ),
        _Stage.failed => Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _button(
                t,
                label: 'Try again',
                icon: Icons.refresh_rounded,
                primary: true,
                onTap: _start,
              ),
              const SizedBox(height: 8),
              _hint(t, _error),
              TextButton(
                onPressed: _openLink,
                child: Text(
                  'Download in your browser instead',
                  style: TextStyle(fontSize: 13, color: t.text2),
                ),
              ),
            ],
          ),
      },
    );
  }

  Widget _progress(SidifyTokens t) {
    // No content-length means no honest fraction — spin instead of lying.
    final bool measured = _total > 0;
    final double fraction =
        measured ? (_received / _total).clamp(0.0, 1.0) : 0.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                measured
                    ? 'Downloading… ${_mb(_received)} of ${_mb(_total)}'
                    : 'Downloading… ${_mb(_received)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: t.text,
                ),
              ),
            ),
            if (measured)
              Text(
                '${(fraction * 100).round()}%',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: t.text,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: measured ? fraction : null,
            minHeight: 6,
            backgroundColor: t.fill2,
            color: t.text,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(child: _hint(t, 'Keep this page open until it finishes.')),
            TextButton(
              onPressed: _cancel,
              child: Text(
                'Cancel',
                style: TextStyle(fontSize: 13, color: t.text2),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _button(
    SidifyTokens t, {
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool primary = false,
  }) {
    final Color fg = primary ? t.onPrimary : t.text;
    return Material(
      color: primary ? t.primary : t.fill2,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 50,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 19, color: fg),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hint(SidifyTokens t, String text) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12.5, height: 1.4, color: t.text2),
    );
  }

  static String _mb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}


/// The small header card the welcome button lands on: a red tile with a play
/// mark, the other app's name and one line on what it is — drawn in this
/// app's own tokens so the hand-off still looks like one app talking to
/// another, not a page from somewhere else.
class _ComingFromHeader extends StatelessWidget {
  const _ComingFromHeader({required this.t});

  final SidifyTokens t;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: t.brand,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(
            Icons.play_arrow_rounded,
            color: Colors.white,
            size: 28,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                SidStream.appName,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: t.text,
                ),
              ),
              Text(
                'Movies and TV shows, in their own app',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: t.text2),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
