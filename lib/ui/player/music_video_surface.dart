import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/services/music_video_engine.dart';
import '../../core/theme/sidify_theme.dart';

/// Where a song's music video shows: [videoId]'s picture, fitted into
/// ([fit]) or cropped to these bounds. Draws nothing until a frame of
/// that video has landed here, so a caller keeps its still artwork (or
/// the black loading backdrop) underneath and the picture fades in over
/// it — BitChord's `AndroidMusicVideo`, in Flutter.
///
/// Only the topmost claimed surface draws: the fullscreen player over
/// the full player over the mini player. Everyone else renders nothing
/// and keeps its artwork.
class MusicVideoSurface extends StatefulWidget {
  const MusicVideoSurface({
    super.key,
    required this.videoId,
    required this.fit,
    this.priority = 1,
    this.onRenderedChanged,
  });

  final String videoId;

  /// True letterboxes the picture at its own shape; false crops it to fill.
  final bool fit;

  /// Which surface wins when two are mounted.
  final int priority;
  final ValueChanged<bool>? onRenderedChanged;

  @override
  State<MusicVideoSurface> createState() => _MusicVideoSurfaceState();
}

class _MusicVideoSurfaceState extends State<MusicVideoSurface> {
  static int _nextId = 0;

  late final String _surfaceId = 'music-video-surface-${_nextId++}';
  bool _reported = false;

  MusicVideoEngine get _engine => MusicVideoEngine.instance;

  @override
  void initState() {
    super.initState();
    final String videoId = widget.videoId;
    final int priority = widget.priority;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _engine.claimSurface(_surfaceId, priority, videoId);
    });
  }

  @override
  void didUpdateWidget(MusicVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId ||
        oldWidget.priority != widget.priority) {
      final String videoId = widget.videoId;
      final int priority = widget.priority;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _engine.claimSurface(_surfaceId, priority, videoId);
      });
    }
  }

  @override
  void dispose() {
    final String surfaceId = _surfaceId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _engine.releaseSurface(surfaceId);
    });
    if (_reported) {
      final ValueChanged<bool>? report = widget.onRenderedChanged;
      WidgetsBinding.instance.addPostFrameCallback((_) => report?.call(false));
    }
    super.dispose();
  }

  void _report(bool rendered) {
    if (rendered == _reported) return;
    _reported = rendered;
    final ValueChanged<bool>? report = widget.onRenderedChanged;
    WidgetsBinding.instance.addPostFrameCallback((_) => report?.call(rendered));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _engine,
      builder: (BuildContext context, Widget? _) {
        final VideoPlayerController? controller = _engine.controller;
        final bool isTop = _engine.topSurfaceId == _surfaceId;
        final bool ready = controller != null &&
            controller.value.isInitialized &&
            _engine.shownVideoId == widget.videoId;
        final bool rendered = isTop && ready;
        _report(rendered);
        if (!isTop || controller == null || !controller.value.isInitialized) {
          return const SizedBox.shrink();
        }
        final Size size = controller.value.size;
        if (size.width <= 0 || size.height <= 0) {
          return const SizedBox.shrink();
        }
        return AnimatedOpacity(
          opacity: rendered ? 1 : 0,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOut,
          child: FittedBox(
            fit: widget.fit ? BoxFit.contain : BoxFit.cover,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: VideoPlayer(controller),
            ),
          ),
        );
      },
    );
  }
}

/// What stands in for a music video until its first frame lands: black
/// with a spinner, rather than the still artwork.
class VideoLoadingBackdrop extends StatelessWidget {
  const VideoLoadingBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Colors.black,
      child: Center(
        child: SizedBox(
          width: 36,
          height: 36,
          child: CircularProgressIndicator(
            color: Colors.white,
            strokeWidth: 3,
          ),
        ),
      ),
    );
  }
}

/// The corner boxes over a music video: the picture mode's sound switch —
/// a speaker that mutes the video and leaves the audio alone, so the video
/// can play silently in Artwork mode — and the quality box, and the
/// fullscreen button. BitChord's `VideoCornerControls`, drawn the same way.
class MusicVideoCornerControls extends StatelessWidget {
  const MusicVideoCornerControls({
    super.key,
    required this.videoId,
    required this.fullscreen,
    required this.onToggleFullscreen,
    this.showSoundSwitch = true,
  });

  final String videoId;
  final bool fullscreen;
  final VoidCallback onToggleFullscreen;

  /// Whether the corner carries the video sound switch. Off where the sound
  /// belongs to the picture alone (a fullscreen viewer).
  final bool showSoundSwitch;

  @override
  Widget build(BuildContext context) {
    final MusicVideoEngine engine = MusicVideoEngine.instance;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showSoundSwitch)
          ListenableBuilder(
            listenable: engine,
            builder: (BuildContext context, Widget? _) {
              final bool muted = engine.videoSoundMuted;
              return GestureDetector(
                onTap: () => engine.setVideoSoundMuted(!muted),
                child: Container(
                  width: 30,
                  height: 30,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.38),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    size: 17,
                    color: Colors.white,
                  ),
                ),
              );
            },
          ),
        ListenableBuilder(
          listenable: engine,
          builder: (BuildContext context, Widget? _) {
            if (engine.heights.length < 2) return const SizedBox.shrink();
            final String label = engine.selectedHeight != null
                ? videoQualityLabel(engine.selectedHeight!)
                : 'Auto';
            return GestureDetector(
              onTap: () => showMusicVideoQualitySheet(context, videoId),
              child: Container(
                height: 30,
                constraints: const BoxConstraints(minWidth: 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.38),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
            );
          },
        ),
        if (engine.heights.length >= 2) const SizedBox(width: 6),
        GestureDetector(
          onTap: onToggleFullscreen,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.38),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              fullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              size: 22,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}

/// The quality list: Auto, then every height this video offers, the one
/// playing marked — plus the hand switch to audio-only for this video.
/// Picking one holds it from now on, for the next video too.
Future<void> showMusicVideoQualitySheet(BuildContext context, String videoId) {
  final MusicVideoEngine engine = MusicVideoEngine.instance;
  final SidifyTokens t = context.sidify;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: t.raised,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (BuildContext context) {
      return ListenableBuilder(
        listenable: engine,
        builder: (BuildContext context, Widget? _) {
          final int? selected = engine.selectedHeight;
          final bool audioOnly = engine.isAudioOnly(videoId);
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                  child: Text(
                    'Video quality',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: t.text,
                    ),
                  ),
                ),
                _QualityRow(
                  name: 'Auto',
                  detail: engine.heldHeight == null && selected != null
                      ? videoQualityLabel(selected)
                      : null,
                  active: engine.heldHeight == null && !audioOnly,
                  onTap: () {
                    engine.setQuality(null);
                    Navigator.of(context).pop();
                  },
                ),
                for (final int height in engine.heights)
                  _QualityRow(
                    name: videoQualityLabel(height),
                    detail: '${height}p',
                    active:
                        engine.heldHeight != null && selected == height,
                    onTap: () {
                      engine.setQuality(height);
                      Navigator.of(context).pop();
                    },
                  ),
                const SizedBox(height: 6),
                _QualityRow(
                  name: 'Audio only',
                  detail: audioOnly ? 'On' : null,
                  active: audioOnly,
                  onTap: () {
                    engine.setAudioOnly(videoId, !audioOnly);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 12),
              ],
            ),
          );
        },
      );
    },
  );
}

class _QualityRow extends StatelessWidget {
  const _QualityRow({
    required this.name,
    required this.detail,
    required this.active,
    required this.onTap,
  });

  final String name;
  final String? detail;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SidifyTokens t = context.sidify;
    return GestureDetector(
      onTap: active ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: active ? 0.10 : 0.05),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                  color: t.text.withValues(alpha: active ? 1 : 0.85),
                ),
              ),
            ),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(
                  detail!,
                  style: TextStyle(fontSize: 12, color: t.text2),
                ),
              ),
            SizedBox(
              width: 20,
              height: 20,
              child: active
                  ? Icon(Icons.check_rounded, size: 20, color: t.text)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
