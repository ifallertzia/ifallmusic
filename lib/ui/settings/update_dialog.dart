import 'dart:async';

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/branding.dart';
import '../../config/foss_build.dart';
import '../../core/services/app_feedback.dart';
import '../../core/services/settings_service.dart';
import '../../core/services/update_service.dart';
import '../../core/theme/sidify_theme.dart';

/// Opens the in-app updater: it checks GitHub Releases, and when a newer build
/// is published it offers **Download now** — which pulls the APK with a live
/// progress hairline and then hands it to the Android installer.
///
/// The APK it installs is signed with the same release key as always, so it
/// lands over the current app with no conflict (see docs/RELEASE_SIGNING.md).
bool updateDialogOpen = false;

/// The alert's own metrics, the way iOS draws a system alert: a fixed narrow
/// card, a 14pt corner and 44pt full-bleed action rows — the same numbers
/// BitChord's software-update notice uses.
const double _alertWidth = 272;
const double _alertCorner = 14;
const double _actionHeight = 44;

/// How much of the card the release notes may fill before they scroll.
const double _notesMaxHeight = 190;

Future<void> showUpdateDialog(BuildContext context, {UpdateInfo? info}) async {
  if (!FossBuild.githubUpdaterEnabled) return;
  if (updateDialogOpen) return;
  updateDialogOpen = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (_) =>
          _UpdateDialog(service: UpdateService(), initialInfo: info),
    );
  } finally {
    updateDialogOpen = false;
  }
}

/// The same alert, opened straight into a state a test names — **for tests
/// only**. The real check talks to GitHub, and a widget test has no network.
Future<void> showUpdateDialogForTest(
  BuildContext context, {
  required UpdateInfo? info,
  required UpdateFailure? failure,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(
      service: UpdateService(),
      initialInfo: info,
      testFailure: failure,
    ),
  );
}

/// Where the updater is in its flow.
enum _Stage {
  checking,
  couldNotCheck,
  upToDate,
  available,
  downloading,
  ready,
  failed,
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.service,
    this.initialInfo,
    this.testFailure,
  });

  final UpdateInfo? initialInfo;

  final UpdateService service;

  /// Test seam: a failure to open the dialog in, instead of running the
  /// network check. Null in the app.
  final UpdateFailure? testFailure;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  /// A 20 MB APK on a slow mobile connection still lands inside this; the cap
  /// exists so a stalled download can never trap the listener in the dialog.
  static const Duration _downloadTimeout = Duration(minutes: 10);

  _Stage _stage = _Stage.checking;
  UpdateInfo? _info;
  String? _apkPath;
  double _progress = 0;
  String _error = '';
  /// Why the last check could not finish — a spent GitHub rate limit reads
  /// very differently from a dead connection, and only the service knows
  /// which it was.
  UpdateFailure? _failure;

  @override
  void initState() {
    super.initState();
    if (widget.testFailure != null && widget.initialInfo == null) {
      _failure = widget.testFailure;
      _stage = _Stage.couldNotCheck;
    } else if (widget.initialInfo != null) {
      _info = widget.initialInfo;
      _stage = _Stage.available;
    } else {
      unawaited(_check());
    }
  }

  @override
  void dispose() {
    widget.service.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    UpdateInfo? info;
    try {
      info = await widget.service.check();
    } catch (_) {
      info = null;
    }
    if (!mounted) return;
    setState(() {
      _info = info;
      _failure = widget.service.lastFailure;
      _stage = info == null
          ? _Stage.couldNotCheck
          : info.hasUpdate
              ? _Stage.available
              : _Stage.upToDate;
    });
  }

  /// The way out that always works: the release page in a browser, where the
  /// APK sits behind no API at all. Used when the check or the download cannot
  /// finish inside the app.
  Future<void> _openInBrowser() async {
    final Uri uri = Uri.parse(
      _info?.releaseUrl ?? UpdateService.releasePageUrl,
    );
    bool opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      showAppNotice(
        'Could not open the browser. The release page is '
        '${UpdateService.releasePageUrl}',
        duration: const Duration(seconds: 6),
      );
    }
  }

  /// Downloads the release APK, reporting progress, then opens the installer.
  Future<void> _updateNow() async {
    final String? url = _info?.apkUrl;
    if (url == null) return;
    setState(() {
      _stage = _Stage.downloading;
      _progress = 0;
      _error = '';
    });
    try {
      final String path = await widget.service
          .downloadApk(
            url,
            onProgress: (double fraction, int _) {
              if (mounted) setState(() => _progress = fraction);
            },
          )
          .timeout(_downloadTimeout);
      if (!mounted) return;
      _apkPath = path;
      setState(() => _progress = 1);
      await _install();
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = 'The download took too long. What has arrived is kept — '
            'Try again continues from there.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = 'The download did not finish. What has arrived is kept — '
            'Try again continues from there, or open the release page in a '
            'browser.';
      });
    }
  }

  /// Hands the APK to Android's package installer — the system prompt is what
  /// actually installs it. Kept as its own step so the listener can re-open the
  /// installer if they backed out of the prompt.
  Future<void> _install() async {
    final String? path = _apkPath;
    if (path == null) return;
    if (mounted) setState(() => _stage = _Stage.ready);
    try {
      await widget.service.install(path);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = 'Sidify could not open the installer. Try again, and allow '
            '"Install unknown apps" for Sidify if Android asks — or open the '
            'release page in a browser.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final SidifyTokens t = context.sidify;
    // Frost is the alert's material, but it is the app's own setting that
    // turns it on — and a device that has asked for no animation is the one
    // least able to afford a full-card backdrop blur, so there the card is a
    // flat, solid pane instead.
    final bool glass = context.watch<SettingsService>().liquidGlass &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    // Restraint at huge system font scales: the card keeps its shape and the
    // action rows stay inside it instead of pushing past the edge.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: SizedBox(
          width: _alertWidth,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_alertCorner),
            child: BackdropFilter(
              // The frost is the card: a blur of the page behind it and a
              // quiet tint over that, the way iOS draws an alert.
              filter: ImageFilter.blur(
                sigmaX: glass ? 22 : 0,
                sigmaY: glass ? 22 : 0,
              ),
              child: ColoredBox(
                color: t.isDark
                    ? const Color(0xFF1C1C1E).withValues(alpha: 0.86)
                    : const Color(0xFFF7F7F9).withValues(alpha: 0.92),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 19, 16, 18),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              'Software Update',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                color: t.text,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _bodyLine,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                color: t.text,
                              ),
                            ),
                            if (_stage == _Stage.downloading ||
                                _stage == _Stage.ready ||
                                _stage == _Stage.failed)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: _progressRow(t),
                              ),
                            if (_stage == _Stage.failed && _error.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  _error,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11,
                                    height: 1.3,
                                    color: t.danger,
                                  ),
                                ),
                              ),
                            if (_stage == _Stage.available && _notes.isNotEmpty)
                              ...<Widget>[
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: _AlertRule(t: t),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      "WHAT'S NEW",
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.3,
                                        color: t.text2,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxHeight: _notesMaxHeight,
                                  ),
                                  child: SingleChildScrollView(
                                    child: _ReleaseNotes(text: _notes, t: t),
                                  ),
                                ),
                              ],
                          ],
                        ),
                      ),
                    ),
                    ..._actions(t),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The card's own line, one per stage — the same sentence BitChord's alert
  /// says, with this app's name in it.
  String get _bodyLine {
    final String version = _info?.latestLabel ?? '';
    final String app = SidifyBranding.appName;
    switch (_stage) {
      case _Stage.checking:
        return 'Checking for updates…';
      case _Stage.couldNotCheck:
        // The reason decides the sentence. A spent GitHub rate limit is not
        // the listener's connection and saying it is sent them to check a
        // network that was working the whole time.
        switch (_failure?.kind) {
          case UpdateFailureKind.rateLimited:
            return 'GitHub is limiting update checks on this network right '
                'now. You can download this update in your browser instead.';
          case UpdateFailureKind.releaseIncomplete:
            return 'The newest release is missing its APK. Open the release '
                'page to download the latest $app.';
          case UpdateFailureKind.unreachable:
          case null:
            return 'Could not reach GitHub. Check the connection, or open the '
                'release page in your browser.';
        }
      case _Stage.upToDate:
        return '$app ${_info?.currentVersion ?? SidifyBranding.versionLabel} '
            'is the latest build.';
      case _Stage.available:
        {
          final String size = _info?.sizeLabel ?? '';
          return size.isEmpty
              ? '$app $version is available to download.'
              : '$app $version is available to download ($size).';
        }
      case _Stage.downloading:
        return 'Downloading $app $version…';
      case _Stage.ready:
        return '$app $version is ready to install.';
      case _Stage.failed:
        return 'Couldn’t download $app $version.';
    }
  }

  /// The release's own notes, kept as plain prose — headings, list markers and
  /// bold marks are stripped, so a GitHub changelog reads as a paragraph in
  /// the alert instead of raw Markdown.
  String get _notes {
    final String raw = _info?.notes ?? '';
    if (raw.trim().isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
        .replaceAll(RegExp(r'\*\*(.+?)\*\*'), r'$1')
        .replaceAll(RegExp(r'\*(.+?)\*'), r'$1')
        .replaceAll(RegExp(r'`(.+?)`'), r'$1')
        .replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '• ')
        .replaceAll(RegExp(r'\[(.+?)\]\((.+?)\)'), r'$1')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  /// The download's progress, a thin fill across a hairline track — the same
  /// weight as the alert's own rules, so it reads as part of the card rather
  /// than a widget bolted onto it.
  Widget _progressRow(SidifyTokens t) {
    final bool downloading = _stage == _Stage.downloading;
    final bool measured = _progress > 0;
    return Column(
      children: <Widget>[
        if (downloading)
          Text(
            measured ? '${(_progress * 100).round()}%' : '…',
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: t.text2,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: downloading ? (measured ? _progress : null) : 1,
              minHeight: 4,
              backgroundColor: t.text.withValues(alpha: 0.14),
              color: t.text,
            ),
          ),
        ),
      ],
    );
  }

  /// Full-bleed action rows with a hairline between them, the way an iOS alert
  /// stacks its choices under the message: neither one is a trap, and only the
  /// weight of the type says which is the default.
  List<Widget> _actions(SidifyTokens t) {
    Widget row(
      String label,
      VoidCallback onTap, {
      bool emphasised = false,
    }) {
      return _AlertAction(
        label: label,
        emphasised: emphasised,
        t: t,
        onTap: onTap,
      );
    }

    switch (_stage) {
      case _Stage.checking:
        return const <Widget>[];
      case _Stage.couldNotCheck:
        return <Widget>[
          _AlertRule(t: t),
          row('Download in browser', _openInBrowser, emphasised: true),
          _AlertRule(t: t),
          row('Try again', _check),
          _AlertRule(t: t),
          row('Close', () => Navigator.of(context).pop()),
        ];
      case _Stage.upToDate:
        return <Widget>[
          _AlertRule(t: t),
          row('OK', () => Navigator.of(context).pop()),
        ];
      case _Stage.available:
        return <Widget>[
          _AlertRule(t: t),
          row('Download now', _updateNow, emphasised: true),
          _AlertRule(t: t),
          row('Remind me later', () => Navigator.of(context).pop()),
        ];
      case _Stage.downloading:
        return <Widget>[
          _AlertRule(t: t),
          // Mid-download, backing out only closes the alert; the download
          // keeps going and Settings re-opens this.
          row('Hide', () => Navigator.of(context).pop()),
        ];
      case _Stage.ready:
        return <Widget>[
          _AlertRule(t: t),
          row('Install now', _install, emphasised: true),
          _AlertRule(t: t),
          row('Later', () => Navigator.of(context).pop()),
        ];
      case _Stage.failed:
        return <Widget>[
          _AlertRule(t: t),
          row('Try again', _updateNow, emphasised: true),
          _AlertRule(t: t),
          row('Download in browser', _openInBrowser),
          _AlertRule(t: t),
          row('Later', () => Navigator.of(context).pop()),
        ];
    }
  }
}

/// A full-bleed action row. Tinted rather than filled: the two read as equals
/// in weight and only the font differentiates the default action.
class _AlertAction extends StatefulWidget {
  const _AlertAction({
    required this.label,
    required this.emphasised,
    required this.t,
    required this.onTap,
  });

  final String label;
  final bool emphasised;
  final SidifyTokens t;
  final VoidCallback onTap;

  @override
  State<_AlertAction> createState() => _AlertActionState();
}

class _AlertActionState extends State<_AlertAction> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: Container(
        height: _actionHeight,
        alignment: Alignment.center,
        color: _down
            ? widget.t.text.withValues(alpha: 0.09)
            : Colors.transparent,
        child: Text(
          widget.label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 17,
            fontWeight:
                widget.emphasised ? FontWeight.w600 : FontWeight.w400,
            color: widget.t.isDark
                ? const Color(0xFF0A84FF)
                : const Color(0xFF007AFF),
          ),
        ),
      ),
    );
  }
}

/// Hairline separator — a 1px rule reads as a bar at this scale.
class _AlertRule extends StatelessWidget {
  const _AlertRule({required this.t});

  final SidifyTokens t;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.5,
      color: t.text.withValues(alpha: 0.14),
    );
  }
}

/// The release notes as a small, quiet block: a paragraph in the alert's own
/// voice, not a Markdown renderer.
class _ReleaseNotes extends StatelessWidget {
  const _ReleaseNotes({required this.text, required this.t});

  final String text;
  final SidifyTokens t;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.start,
      style: TextStyle(
        fontSize: 12,
        height: 1.45,
        color: t.text.withValues(alpha: 0.78),
      ),
    );
  }
}
