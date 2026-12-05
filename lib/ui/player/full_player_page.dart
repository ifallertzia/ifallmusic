import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../../core/models/song.dart';
import '../../core/services/app_feedback.dart';
import '../../core/services/library_service.dart';
import '../../core/services/listen_together_service.dart';
import '../../core/services/music_download_service.dart';
import '../../core/services/playback_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/sidify_theme.dart';
import '../../core/utils/format.dart';
import '../artist/artist_page.dart';
import '../rooms/room_transport.dart';
import '../shell/sidify_routes.dart';
import '../shell/sidify_shell_controller.dart';
import '../widgets/sidify_widgets.dart';
import '../widgets/song_menu.dart';
import 'lyrics_view.dart';
import 'music_video_fullscreen_page.dart';
import 'music_video_surface.dart';
import 'player_palette.dart';
import 'player_sheets.dart';
import 'waveform_seek_bar.dart';

/// Now Playing — full screen, over everything (the web app's `NowPlaying`).
///
/// The composition is deliberately quiet: the sleeve, the track's name, one
/// thin timeline, and the transport. The screen's colour is the artwork's own
/// hue taken deep and desaturated ([PlayerBackdrop]) — no blurred glow behind
/// the cover and no lit spot under the controls. Lyrics and the queue take the
/// artwork's place, so nothing below the header has to move when they open.
class FullPlayerPage extends StatefulWidget {
  const FullPlayerPage({super.key});

  @override
  State<FullPlayerPage> createState() => _FullPlayerPageState();
}

class _FullPlayerPageState extends State<FullPlayerPage> {
  String _view = 'art'; // art | lyrics | queue
  double _dragDy = 0;
  bool _videoRendered = false;
  String? _videoRenderedFor;

  void _toggleView(String v) => setState(() => _view = _view == v ? 'art' : v);

  @override
  Widget build(BuildContext context) {
    final PlaybackService playback = context.watch<PlaybackService>();
    final SettingsService settings = context.watch<SettingsService>();
    final bool inRoom = context.watch<JamService>().inRoom;
    final Song? song = playback.current;
    if (song == null) {
      return const Scaffold(
          backgroundColor: Colors.black, body: SizedBox.shrink());
    }
    final bool reduce = settings.reduceMotion;

    return Scaffold(
      // The backdrop paints over this; black keeps the first frame honest
      // before the sleeve's colours have been sampled.
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          MeshBackdropFor(
            artworkUrl: song.thumbnailUrl,
            dynamicColor: settings.dynamicColor,
            reduceMotion: reduce,
          ),
          SafeArea(
            child: Column(
              children: <Widget>[
                // Header — also the drag handle.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (DragUpdateDetails d) =>
                      _dragDy += d.delta.dy,
                  onVerticalDragEnd: (_) {
                    if (_dragDy > 90) Navigator.of(context).pop();
                    _dragDy = 0;
                  },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: Column(
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        Row(
                          children: <Widget>[
                            _glassBtn(
                              Icons.keyboard_arrow_down_rounded,
                              'Close',
                              () => Navigator.of(context).pop(),
                              size: 36,
                              iconSize: 24,
                            ),
                            Expanded(
                              child: _playingFrom(context),
                            ),
                            _glassBtn(
                              Icons.people_rounded,
                              'Listen together',
                              () {
                                Navigator.of(context).pop();
                                context
                                    .read<SidifyShellController>()
                                    .goTogether();
                              },
                              size: 36,
                              iconSize: 19,
                              active: inRoom,
                            ),
                            const SizedBox(width: 10),
                            _glassBtn(
                              Icons.more_horiz_rounded,
                              'More',
                              () => showSongMenu(context, song),
                              size: 36,
                              iconSize: 22,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _view == 'art'
                      ? _artwork(context, song, playback, reduce)
                      : _view == 'lyrics'
                          ? Column(
                              children: <Widget>[
                                _compactHead(context, song),
                                Expanded(
                                  child: LyricsPane(
                                    key: ValueKey<String>(song.id),
                                    song: song,
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              children: <Widget>[
                                _compactHead(context, song),
                                const Expanded(child: _PlayerQueue()),
                              ],
                            ),
                ),
                if (_view == 'art') _titleRow(context, song),
                _scrubber(context, song, playback),
                _transport(context, playback),
                _volumeRow(context, playback),
                _bottomRow(context, song, playback),
                _upNext(context, playback),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _playingFrom(BuildContext context) {
    final JamService jam = context.watch<JamService>();
    final bool inRoom = jam.inRoom;
    return Column(
      children: <Widget>[
        Text(
          inRoom ? 'LISTEN TOGETHER' : 'PLAYING FROM',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.08,
            color: Colors.white.withValues(alpha: 0.55),
          ),
        ),
        Text(
          inRoom ? 'Sidify room ${jam.code ?? ''}' : 'Sidify',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ],
    );
  }

  /// The sleeve, square, on its own. One controlled shadow for separation —
  /// no halo, no blurred copy, nothing behind it but the screen colour.
  ///
  /// A music video takes the sleeve's seat at its own 16:9 instead: black
  /// with a spinner until its first frame lands, the picture fading in
  /// over it, and BitChord's corner boxes (quality + fullscreen) in the
  /// top-right. The silent picture follows the audio clock — see
  /// `MusicVideoEngine`.
  Widget _artwork(
    BuildContext context,
    Song song,
    PlaybackService playback,
    bool reduce,
  ) {
    final bool videoReady =
        _videoRendered && _videoRenderedFor == song.id;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
        child: ConstrainedBox(
          // The same responsive rule as before — the sleeve takes the width it
          // is given — with a ceiling so a tablet does not get a wall of art.
          constraints: const BoxConstraints(maxWidth: 420),
          child: AnimatedScale(
            scale: playback.isPlaying || reduce ? 1 : 0.9,
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOut,
            child: song.hasVideoPicture
                ? AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          if (!videoReady) const VideoLoadingBackdrop(),
                          MusicVideoSurface(
                            key: ValueKey<String>(song.id),
                            videoId: song.id,
                            fit: true,
                            priority: 2,
                            onRenderedChanged: (bool rendered) {
                              if (mounted) {
                                setState(() {
                                  _videoRendered = rendered;
                                  _videoRenderedFor = song.id;
                                });
                              }
                            },
                          ),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: MusicVideoCornerControls(
                              videoId: song.id,
                              fullscreen: false,
                              onToggleFullscreen: () =>
                                  _openVideoFullscreen(context, song),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : AspectRatio(
                    aspectRatio: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.42),
                            blurRadius: 30,
                            spreadRadius: -8,
                            offset: const Offset(0, 16),
                          ),
                        ],
                      ),
                      child: Artwork(url: song.thumbnailUrl, radius: 14),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  void _openVideoFullscreen(BuildContext context, Song song) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MusicVideoFullscreenPage(song: song),
        settings:
            const RouteSettings(name: SidifyRoutes.musicVideoFullscreen),
      ),
    );
  }

  Widget _compactHead(BuildContext context, Song song) {
    final LibraryService library = context.watch<LibraryService>();
    final bool liked = library.isLiked(song.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 10, 26, 4),
      child: Row(
        children: <Widget>[
          Artwork(url: song.thumbnailUrl, size: 56, radius: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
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
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          _iconAction(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            liked ? 'Liked' : 'Like',
            () => library.toggleLike(song),
            color: liked ? Colors.white : Colors.white.withValues(alpha: 0.72),
          ),
        ],
      ),
    );
  }

  /// Track title, artist and the two actions that belong to the track itself.
  /// Plain icons rather than filled circles: the row is part of the screen's
  /// typography, not a toolbar of buttons.
  Widget _titleRow(BuildContext context, Song song) {
    final LibraryService library = context.watch<LibraryService>();
    final MusicDownloadService downloads = context.watch<MusicDownloadService>();
    final bool liked = library.isLiked(song.id);
    final bool offline = downloads.isDownloaded(song.id);
    return Padding(
      // 28 on the left lines the title up with the timeline and the volume
      // slider; 18 on the right is what leaves the two bare icons the same
      // 28px of air once their own 44px hit boxes are counted.
      padding: const EdgeInsets.fromLTRB(28, 10, 18, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  song.title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 20,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: <Widget>[
                    Flexible(
                      child: GestureDetector(
                        onTap: () {
                          Navigator.of(context).pop();
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ArtistPage(
                                name: song.artist,
                                channelId: song.channelId ?? song.artistId,
                              ),
                              settings:
                                  const RouteSettings(name: SidifyRoutes.artist),
                            ),
                          );
                        },
                        child: Text(
                          song.artist,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            height: 1.2,
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                        ),
                      ),
                    ),
                    // The offline marker the timeline used to carry, kept as a
                    // quiet word next to the name instead of a label under the
                    // progress line.
                    if (offline)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          'OFFLINE',
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.06,
                            color: Colors.white.withValues(alpha: 0.42),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          _iconAction(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            liked ? 'Liked' : 'Like',
            () => library.toggleLike(song),
            color: liked ? Colors.white : Colors.white.withValues(alpha: 0.78),
          ),
          _iconAction(
            Icons.more_horiz_rounded,
            'More',
            () => showSongMenu(context, song),
          ),
        ],
      ),
    );
  }

  /// Artwork-tinted wave driven by the existing audio position stream.
  /// Seeking still delegates to PlaybackService; volume is independent.
  Widget _scrubber(
    BuildContext context,
    Song song,
    PlaybackService playback,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
      child: _Timeline(key: ValueKey(song.id), song: song, playback: playback),
    );
  }

  /// Transport: shuffle · previous · play · next · repeat. The primaries carry
  /// the weight by size alone — no filled circles behind them.
  Widget _transport(BuildContext context, PlaybackService playback) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 2, 22, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          _modeBtn(
            Icons.shuffle_rounded,
            'Shuffle',
            playback.shuffleEnabled,
            () {
              if (!roomModeNotice(context)) playback.toggleShuffle();
            },
          ),
          _transportBtn(
            Icons.skip_previous_rounded,
            34,
            56,
            () {
              if (!roomTransport(context, playback, 'previous')) {
                playback.previous();
              }
            },
          ),
          _transportBtn(
            playback.isPlaying
                ? Icons.pause_rounded
                : Icons.play_arrow_rounded,
            52,
            72,
            () {
              if (!roomTransport(context, playback, 'toggle')) {
                playback.togglePlayPause();
              }
            },
            loading: playback.isLoading,
            primary: true,
          ),
          _transportBtn(
            Icons.skip_next_rounded,
            34,
            56,
            () {
              if (!roomTransport(context, playback, 'next')) playback.next();
            },
          ),
          _modeBtn(
            playback.loopMode == LoopMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            'Repeat',
            playback.loopMode != LoopMode.off,
            () {
              if (!roomModeNotice(context)) playback.cycleLoopMode();
            },
          ),
        ],
      ),
    );
  }

  Widget _transportBtn(
    IconData icon,
    double iconSize,
    double box,
    VoidCallback onTap, {
    bool loading = false,
    bool primary = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      // The whole 56 / 72px cell answers, not just the glyph inside it.
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: box,
        height: 64,
        child: Center(
          child: loading
              ? SizedBox(
                  width: primary ? 30 : 24,
                  height: primary ? 30 : 24,
                  child: const CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2.4,
                  ),
                )
              : Icon(
                  icon,
                  size: iconSize,
                  // The play button is the loudest thing in the row; the rest
                  // sit a step back so the eye lands on it first.
                  color: primary
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.88),
                ),
        ),
      ),
    );
  }

  /// A mode toggle next to the transport: the icon, and a dot when it is on.
  Widget _modeBtn(
    IconData icon,
    String label,
    bool on,
    VoidCallback onTap,
  ) {
    return Semantics(
      label: label,
      selected: on,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 56,
          height: 64,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                icon,
                size: 21,
                color: on
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.55),
              ),
              const SizedBox(height: 4),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: on
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.001),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _volumeRow(BuildContext context, PlaybackService playback) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 6, 28, 0),
      child: Row(
        children: <Widget>[
          Icon(
            playback.volume == 0
                ? Icons.volume_off_rounded
                : Icons.volume_down_rounded,
            size: 15,
            color: Colors.white.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _SidifySlider(
              value: playback.volume.clamp(0.0, 1.0),
              onSeek: playback.setVolume,
              live: true,
            ),
          ),
          const SizedBox(width: 10),
          Icon(
            Icons.volume_up_rounded,
            size: 15,
            color: Colors.white.withValues(alpha: 0.5),
          ),
        ],
      ),
    );
  }

  /// The secondary row: the sound panel on the left (speed, sleep, crossfade
  /// and the equalizer live behind it), lyrics / download in the capsule, the
  /// queue on the right. Same taps as ever, quieter surfaces.
  Widget _bottomRow(
    BuildContext context,
    Song song,
    PlaybackService playback,
  ) {
    final bool isQueue = _view == 'queue';
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          _glyphToggle(
            Icons.spatial_audio_rounded,
            'Playback',
            false,
            () => showPlaybackSheet(context),
          ),
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
                width: 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: isQueue
                  ? <Widget>[
                      _capsuleBtn(
                        Icons.shuffle_rounded,
                        'Shuffle',
                        playback.shuffleEnabled,
                        () {
                          if (!roomModeNotice(context)) {
                            playback.toggleShuffle();
                          }
                        },
                      ),
                      _capsuleDivider(),
                      _capsuleBtn(
                        playback.loopMode == LoopMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        'Repeat',
                        playback.loopMode != LoopMode.off,
                        () {
                          if (!roomModeNotice(context)) {
                            playback.cycleLoopMode();
                          }
                        },
                      ),
                      _capsuleDivider(),
                      _capsuleBtn(
                        Icons.all_inclusive_rounded,
                        'AutoPlay',
                        context.watch<SettingsService>().autoplay,
                        () => context.read<SettingsService>().setAutoplay(
                              !context.read<SettingsService>().autoplay,
                            ),
                      ),
                    ]
                  : <Widget>[
                      _capsuleBtn(
                        Icons.lyrics_rounded,
                        'Lyrics',
                        _view == 'lyrics',
                        () => _toggleView('lyrics'),
                        wide: true,
                      ),
                      _capsuleDivider(),
                      _DownloadCapsule(song: song),
                    ],
            ),
          ),
          _glyphToggle(
            Icons.queue_music_rounded,
            'Queue',
            isQueue,
            () => _toggleView('queue'),
          ),
        ],
      ),
    );
  }

  /// A secondary action: a soft rounded pane that lights up only when it is on
  /// or pressed — enough to read as glass, not enough to compete with the
  /// transport above it.
  Widget _glyphToggle(
    IconData icon,
    String label,
    bool on,
    VoidCallback onTap,
  ) {
    return Semantics(
      label: label,
      selected: on,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: on ? 0.94 : 0.07),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: Colors.white.withValues(alpha: on ? 0 : 0.10),
              width: 0.7,
            ),
          ),
          child: Icon(
            icon,
            size: 21,
            color: on ? Colors.black : Colors.white.withValues(alpha: 0.85),
          ),
        ),
      ),
    );
  }

  Widget _capsuleBtn(
    IconData icon,
    String label,
    bool on,
    VoidCallback onTap, {
    bool wide = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        constraints: BoxConstraints(minWidth: wide ? 44 : 44),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: on ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 19,
              color: on ? Colors.black : Colors.white.withValues(alpha: 0.85),
            ),
          ],
        ),
      ),
    );
  }

  Widget _capsuleDivider() => Container(
        width: 1,
        height: 18,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        color: Colors.white.withValues(alpha: 0.14),
      );

  Widget _upNext(BuildContext context, PlaybackService playback) {
    final Song? next = playback.nextUp;
    if (next == null) return const SizedBox(height: 8);
    return GestureDetector(
      onTap: () => setState(() => _view = 'queue'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Text(
              'UP NEXT',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.06,
                color: Colors.white.withValues(alpha: 0.42),
              ),
            ),
            const SizedBox(width: 8),
            Artwork(url: next.thumbnailUrl, size: 20, radius: 5),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '${next.title} · ${next.artist}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glassBtn(
    IconData icon,
    String label,
    VoidCallback onTap, {
    double size = 34,
    double iconSize = 18,
    bool active = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: active
              ? context.sidify.brand
              : Colors.white.withValues(alpha: 0.14),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.10),
            width: 0.7,
          ),
        ),
        child: Icon(icon, size: iconSize, color: Colors.white),
      ),
    );
  }

  /// A bare icon action — the shape the track's own buttons take, so the row
  /// they live in reads as typography with two affordances rather than a
  /// strip of chips.
  Widget _iconAction(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) {
    return Semantics(
      label: label,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Icon(icon, size: 21, color: color ?? Colors.white),
          ),
        ),
      ),
    );
  }
}

/// Position/remaining labels and drag preview; only this row rebuilds on ticks.
class _Timeline extends StatefulWidget {
  const _Timeline({super.key, required this.song, required this.playback});

  final Song song;
  final PlaybackService playback;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  double? _drag;

  @override
  void didUpdateWidget(_Timeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id) _drag = null;
  }

  static const TextStyle _time = TextStyle(
    fontSize: 11.5,
    height: 1.1,
    fontWeight: FontWeight.w500,
    color: Color(0x9AFFFFFF),
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  Duration get _duration {
    final Duration d = widget.playback.duration;
    return d.inMilliseconds > 0 ? d : (widget.song.duration ?? Duration.zero);
  }

  void _end(bool commit) {
    final double? f = _drag;
    if (f == null) return;
    setState(() => _drag = null);
    if (!commit) return;
    final int ms = (_duration.inMilliseconds * f).round();
    final Duration to = Duration(milliseconds: ms);
    if (!roomSeek(context, widget.playback, to)) widget.playback.seekTo(to);
  }

  @override
  Widget build(BuildContext context) {
    final Duration dur = _duration;
    final int durMs = dur.inMilliseconds;
    return StreamBuilder<Duration>(
      stream: widget.playback.positionStream,
      initialData: widget.playback.position,
      builder: (BuildContext context, AsyncSnapshot<Duration> snap) {
        final Duration pos = snap.data ?? widget.playback.position;
        final double shown = _drag ??
            (durMs > 0 ? (pos.inMilliseconds / durMs).clamp(0.0, 1.0) : 0.0);
        final Duration shownAt = durMs > 0
            ? Duration(milliseconds: (durMs * shown).round())
            : Duration.zero;
        return Column(
          children: <Widget>[
            WaveformSeekBar(
              value: shown,
              enabled: durMs > 0,
              playing: widget.playback.isPlaying && !widget.playback.isLoading,
              artworkUrl: widget.song.thumbnailUrl,
              reduceMotion: context.watch<SettingsService>().reduceMotion,
              onChanged: (double value) => setState(() => _drag = value),
              onEnd: (bool commit) => _end(commit),
            ),
            Row(
              children: <Widget>[
                Text(Fmt.duration(shownAt), style: _time),
                const Spacer(),
                if (durMs > 0)
                  Text('-${Fmt.duration(dur - shownAt)}', style: _time)
                else
                  Text('--:--', style: _time),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The player's volume slider: the same thin hairline as the timeline, no
/// thumb — it is a level, not a position.
class _SidifySlider extends StatefulWidget {
  const _SidifySlider({
    required this.value,
    required this.onSeek,
    this.live = false,
  });

  final double value;
  final ValueChanged<double> onSeek;
  final bool live;

  @override
  State<_SidifySlider> createState() => _SidifySliderState();
}

class _SidifySliderState extends State<_SidifySlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final double v = (_drag ?? widget.value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        void handle(double dx) {
          final double f = (dx / c.maxWidth).clamp(0.0, 1.0);
          setState(() => _drag = f);
          if (widget.live) widget.onSeek(f);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (DragStartDetails d) =>
              handle(d.localPosition.dx),
          onHorizontalDragUpdate: (DragUpdateDetails d) =>
              handle(d.localPosition.dx),
          onHorizontalDragEnd: (_) {
            if (_drag != null && !widget.live) widget.onSeek(_drag!);
            setState(() => _drag = null);
          },
          onTapDown: (TapDownDetails d) {
            handle(d.localPosition.dx);
            if (!widget.live) widget.onSeek(_drag!);
            setState(() => _drag = null);
          },
          child: SizedBox(
            height: 18,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  height: 2,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    height: _drag != null ? 3 : 2,
                    width: (c.maxWidth * v).clamp(0.0, c.maxWidth),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.82),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The capsule's download cell — the seat the Listen Together icon used to
/// have (the room is still one tap away from Home, Library and Settings).
///
/// Tap it and the song is saved for offline listening: the arrow becomes a
/// ring, the percentage counts up in the middle while the ring fills, and a
/// tick lands when the file is on the device. Tapping again while it is still
/// coming down cancels it, exactly like the "…" menu does.
///
/// It reads the same [MusicDownloadService] the Downloads page does, so the
/// ring stays honest when a download was started somewhere else, and it keeps
/// the capsule's height and 44px minimum cell width.
class _DownloadCapsule extends StatelessWidget {
  const _DownloadCapsule({required this.song});

  final Song song;

  Future<void> _tap(
    MusicDownloadService downloads,
    PlaybackService playback,
    MusicDownloadJob? job,
    bool active,
    bool done,
  ) async {
    if (done) {
      showAppNotice('Saved on this device');
      return;
    }
    if (active) {
      downloads.cancel(job);
      showAppNotice('Download cancelled');
      return;
    }
    final MusicDownloadJob result = await downloads.enqueue(song, playback);
    if (result.phase == MusicDownloadPhase.done) {
      showAppNotice('Saved for offline listening');
    }
  }

  @override
  Widget build(BuildContext context) {
    final MusicDownloadService downloads =
        context.watch<MusicDownloadService>();
    final PlaybackService playback = context.read<PlaybackService>();
    final MusicDownloadJob? job = downloads.jobFor(song.id);
    final bool done = downloads.isDownloaded(song.id);
    final bool active = job != null &&
        (job.phase == MusicDownloadPhase.running ||
            job.phase == MusicDownloadPhase.idle);
    final double fraction = (job?.fraction ?? 0.0).clamp(0.0, 1.0);

    return GestureDetector(
      onTap: () => _tap(downloads, playback, job, active, done),
      child: Container(
        height: 32,
        constraints: const BoxConstraints(minWidth: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        child: done
            ? const Icon(Icons.check_rounded, size: 19, color: Colors.white)
            : active
                ? _DownloadRing(fraction: fraction)
                : Icon(
                    Icons.download_rounded,
                    size: 19,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
      ),
    );
  }
}

/// The live ring: 24px inside the capsule, arc filling with the download and
/// the percentage counting up in the middle. While the stream is still being
/// resolved there are no bytes to count, so the ring spins instead of sitting
/// on a misleading 0%.
class _DownloadRing extends StatelessWidget {
  const _DownloadRing({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final bool measured = fraction > 0;
    // 100% belongs to the tick, not to the ring.
    final int pct = (fraction * 100).round().clamp(0, 99);
    return SizedBox(
      width: 24,
      height: 24,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: measured ? fraction : null,
              strokeWidth: 2.2,
              strokeCap: StrokeCap.round,
              color: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.18),
            ),
          ),
          if (measured)
            SizedBox(
              width: 18,
              height: 18,
              // Scaled down rather than clipped: the number can never push the
              // ring wider, whatever the system font scale is.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$pct%',
                  style: TextStyle(
                    fontSize: 9,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The queue inside the player: Now Playing, then Up next — drag to reorder,
/// swipe the × to remove, tap to jump.
class _PlayerQueue extends StatelessWidget {
  const _PlayerQueue();

  @override
  Widget build(BuildContext context) {
    final PlaybackService playback = context.watch<PlaybackService>();
    final List<Song> queue = playback.queue;
    final int index = playback.currentIndex;
    if (queue.isEmpty || index < 0) {
      return const Center(
        child: Text(
          'Nothing in the queue. Play something and it shows up here.',
          style: TextStyle(fontSize: 14, color: Colors.white60),
        ),
      );
    }
    final List<Song> upNext = queue.sublist(index + 1);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
      children: <Widget>[
        const _QueueHeading('Now Playing'),
        _QueueRow(song: queue[index], current: true),
        if (upNext.isNotEmpty) ...<Widget>[
          const _QueueHeading('Up next'),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: upNext.length,
            onReorder: (int from, int to) {
              final List<Song> next = List<Song>.of(queue);
              final Song moved = next.removeAt(index + 1 + from);
              final int insertAt = index + 1 + (to > from ? to - 1 : to);
              next.insert(insertAt, moved);
              playback.reorderQueue(next);
            },
            itemBuilder: (BuildContext context, int i) {
              final Song s = upNext[i];
              return ReorderableDragStartListener(
                key: ValueKey<String>('q-${s.id}-$i'),
                index: i,
                child: _QueueRow(
                  song: s,
                  absIndex: index + 1 + i,
                  onTap: () => playback.skipToIndex(index + 1 + i),
                  onRemove: () => playback.removeFromQueue(index + 1 + i),
                ),
              );
            },
          ),
        ] else
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'AutoPlay lines up similar songs before the queue runs out.',
              style: TextStyle(fontSize: 13, color: Colors.white54),
            ),
          ),
      ],
    );
  }
}

class _QueueHeading extends StatelessWidget {
  const _QueueHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: Colors.white.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.song,
    this.current = false,
    this.absIndex = -1,
    this.onTap,
    this.onRemove,
  });

  final Song song;
  final bool current;
  final int absIndex;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final PlaybackService playback = context.watch<PlaybackService>();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: <Widget>[
              Stack(
                children: <Widget>[
                  Artwork(url: song.thumbnailUrl, size: 44, radius: 8),
                  if (current)
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(
                        child: PlayingBars(
                          paused: !playback.isPlaying,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        color: current
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.92),
                        fontWeight:
                            current ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              if (song.duration != null)
                Text(
                  Fmt.duration(song.duration),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
              if (onRemove != null)
                IconButton(
                  icon: Icon(Icons.close_rounded,
                      size: 16, color: Colors.white.withValues(alpha: 0.6)),
                  onPressed: onRemove,
                ),
              if (!current)
                Icon(Icons.drag_handle_rounded,
                    size: 18, color: Colors.white.withValues(alpha: 0.35)),
            ],
          ),
        ),
      ),
    );
  }
}
