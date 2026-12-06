import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/models/song.dart';
import '../../core/services/playback_service.dart';
import '../../core/utils/format.dart';
import '../rooms/room_transport.dart';
import 'music_video_surface.dart';
import 'thin_seek_bar.dart';

/// A music video across the whole screen, sideways: the picture
/// letterboxed in black with the system bars away. A tap brings the
/// controls up over it — the title, the scrubber and the transport —
/// and they stand down again a few seconds after the last touch while
/// it plays. BitChord's `FullscreenVideoPlayer`, in Flutter.
class MusicVideoFullscreenPage extends StatefulWidget {
  const MusicVideoFullscreenPage({super.key, required this.song});

  final Song song;

  @override
  State<MusicVideoFullscreenPage> createState() =>
      _MusicVideoFullscreenPageState();
}

class _MusicVideoFullscreenPageState extends State<MusicVideoFullscreenPage> {
  static const Duration _controlsIdle = Duration(milliseconds: 3500);

  bool _controlsShown = true;
  bool _rendered = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _restartIdleTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    super.dispose();
  }

  void _restartIdleTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_controlsIdle, () {
      if (mounted && context.read<PlaybackService>().isPlaying) {
        setState(() => _controlsShown = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsShown = !_controlsShown);
    if (_controlsShown) _restartIdleTimer();
  }

  @override
  Widget build(BuildContext context) {
    final PlaybackService playback = context.watch<PlaybackService>();
    final Song song = playback.current ?? widget.song;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleControls,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (!_rendered) const VideoLoadingBackdrop(),
            MusicVideoSurface(
              videoId: song.id,
              fit: true,
              priority: 3,
              onRenderedChanged: (bool rendered) {
                if (mounted && rendered != _rendered) {
                  setState(() => _rendered = rendered);
                }
              },
            ),
            AnimatedOpacity(
              opacity: _controlsShown ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_controlsShown,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Color(0x9E000000),
                        Color(0x00000000),
                        Color(0x00000000),
                        Color(0xC7000000),
                      ],
                      stops: <double>[0, 0.3, 0.55, 1],
                    ),
                  ),
                  child: SafeArea(
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      child: Column(
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    Text(
                                      song.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color:
                                            Colors.white.withValues(alpha: 0.7),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              MusicVideoCornerControls(
                                videoId: song.id,
                                fullscreen: true,
                                // Fullscreen is the picture alone: the sound
                                // switch belongs to the player, where the two
                                // tracks can be balanced.
                                showSoundSwitch: false,
                                onToggleFullscreen: () =>
                                    Navigator.of(context).pop(),
                              ),
                            ],
                          ),
                          const Spacer(),
                          _transport(context, playback),
                          const SizedBox(height: 8),
                          _scrubber(context, playback),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _transport(BuildContext context, PlaybackService playback) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        IconButton(
          onPressed: () {
            _restartIdleTimer();
            if (!roomTransport(context, playback, 'previous')) {
              playback.previous();
            }
          },
          icon: const Icon(Icons.skip_previous_rounded,
              size: 40, color: Colors.white),
        ),
        const SizedBox(width: 16),
        IconButton(
          onPressed: () {
            _restartIdleTimer();
            if (!roomTransport(context, playback, 'toggle')) {
              playback.togglePlayPause();
            }
          },
          icon: Icon(
            playback.isPlaying
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_fill_rounded,
            size: 64,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 16),
        IconButton(
          onPressed: () {
            _restartIdleTimer();
            if (!roomTransport(context, playback, 'next')) playback.next();
          },
          icon: const Icon(Icons.skip_next_rounded,
              size: 40, color: Colors.white),
        ),
      ],
    );
  }

  Widget _scrubber(BuildContext context, PlaybackService playback) {
    return StreamBuilder<Duration>(
      stream: playback.positionStream,
      initialData: playback.position,
      builder: (BuildContext context, AsyncSnapshot<Duration> snapshot) {
        final Duration pos = snapshot.data ?? playback.position;
        final Duration dur = playback.duration;
        final double value = dur.inMilliseconds > 0
            ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
            : 0;
        return Row(
          children: <Widget>[
            Text(
              Fmt.clock(pos),
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(width: 10),
            // The same hairline scrubber as the player: a video deserves the
            // same bar under it that the music does.
            Expanded(
              child: ThinSeekBar(
                value: value,
                touchHeight: 26,
                idleHeight: 3,
                activeHeight: 7,
                onChanged: (double v) {
                  _restartIdleTimer();
                  if (dur.inMilliseconds > 0) {
                    playback.seekTo(Duration(
                      milliseconds: (dur.inMilliseconds * v).round(),
                    ));
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Text(
              Fmt.clock(dur),
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.7),
              ),
            ),
          ],
        );
      },
    );
  }
}
