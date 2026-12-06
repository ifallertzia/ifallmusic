import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/resolved_video_stream.dart';
import '../models/song.dart';
import 'native_bridge.dart';
import 'playback_service.dart';
import 'settings_service.dart';

/// How a video height is named on screen: the marketing name where there
/// is one, the height otherwise (BitChord's `videoQualityLabel`).
String videoQualityLabel(int height) {
  if (height >= 4320) return '8K';
  if (height >= 2160) return '4K';
  if (height >= 1440) return '2K';
  if (height >= 1080) return 'FullHD';
  if (height >= 720) return 'HD';
  return '${height}p';
}

/// A song's moving picture, the BitChord way (`MusicVideoEngine` there):
/// a second, silent player held to the audio engine's clock.
///
/// The audio is untouched — it stays in [PlaybackService] with everything
/// that runs on it (cache, EQ, crossfade, Listen Together) and stays the
/// clock. The picture follows it: its rate nudged a few percent for small
/// drift, a seek for a large one. It streams only while a surface wants
/// it, so a music video playing with the screen off or the player shut
/// costs no more data than the song.
///
/// Surfaces take turns holding the one decoder, the last one mounted in
/// front — the full player over the mini player, fullscreen over either —
/// as only one of them is ever on screen at a time.
class MusicVideoEngine extends ChangeNotifier {
  MusicVideoEngine._();

  static final MusicVideoEngine instance = MusicVideoEngine._();

  /// Past this the picture jumps to the audio; under it, its rate is nudged.
  static const int seekDriftMs = 450;
  static const int ignoreDriftMs = 25;
  static const Duration syncEvery = Duration(milliseconds: 250);

  /// No second seek inside this, while the first is still landing.
  static const Duration seekCooldown = Duration(milliseconds: 1500);

  /// How long the picture outlives its last surface: a rotation, a sheet reopened.
  static const Duration releaseGrace = Duration(seconds: 4);

  /// Where Auto opens, as on the web player: the top of the ladder on
  /// Wi-Fi, a metered-friendly height on mobile data.
  static const int autoHeight = 1080;
  static const int meteredHeight = 480;

  PlaybackService? _playback;
  SettingsService? _settings;

  VideoPlayerController? _controller;
  String? _loadedId;
  String? _shownVideoId;
  double _aspect = 16 / 9;
  List<int> _heights = const <int>[];
  int? _heldHeight;
  int? _activeHeight;

  Timer? _syncTimer;
  Timer? _releaseTimer;

  final Map<String, ({int priority, String videoId, int seq})> _claims =
      <String, ({int priority, String videoId, int seq})>{};
  String? _topSurfaceId;
  int _claimSeq = 0;

  /// Tracks with no picture to show, so a track change back to one doesn't ask again.
  final Set<String> _noPicture = <String>{};

  /// Videos the listener switched to audio-only by hand.
  final Set<String> _audioOnly = <String>{};

  /// Videos whose held height wouldn't decode here, played at [meteredHeight] instead.
  final Set<String> _steppedDown = <String>{};

  bool _loading = false;
  DateTime _lastSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _seekStartedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// How far ahead of the audio a seek is aimed: what the last one took to land.
  Duration _seekLead = const Duration(milliseconds: 250);

  String _networkType = 'wifi';
  DateTime _networkTypeAt = DateTime.fromMillisecondsSinceEpoch(0);

  // -------------------------------------------------------------- getters

  VideoPlayerController? get controller => _controller;
  String? get loadedId => _loadedId;
  String? get shownVideoId => _shownVideoId;
  String? get topSurfaceId => _topSurfaceId;
  double get aspect => _aspect;
  List<int> get heights => _heights;
  int? get heldHeight => _heldHeight;
  int? get activeHeight => _activeHeight;

  /// The height the quality box should name: the held one when the video
  /// offers it, else the one actually on screen.
  int? get selectedHeight {
    final int? held = _heldHeight;
    if (held != null && _heights.contains(held)) return held;
    return _activeHeight;
  }

  bool get _isForeground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  bool _showsPicture(String videoId) =>
      (_settings?.musicVideosEnabled ?? true) &&
      !_audioOnly.contains(videoId);

  // --------------------------------------------------------------- attach

  /// Wires the engine to the audio clock. Called once from app startup;
  /// until then every surface simply shows the still artwork.
  void attach(PlaybackService playback, SettingsService settings) {
    if (identical(_playback, playback)) return;
    _playback = playback;
    _settings = settings;
    _heldHeight = settings.musicVideoQuality;
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(syncEvery, (_) => unawaited(_sync()));
  }

  // -------------------------------------------------------------- surfaces

  /// A surface wants the picture: [surfaceId] at [priority] (fullscreen
  /// highest, then the full player, then the mini player). The highest
  /// priority claim — the latest of equals — is the one that draws.
  void claimSurface(String surfaceId, int priority, String videoId) {
    _releaseTimer?.cancel();
    final ({int priority, String videoId, int seq})? existing =
        _claims[surfaceId];
    _claims[surfaceId] = (
      priority: priority,
      videoId: videoId,
      seq: existing?.seq ?? ++_claimSeq,
    );
    _recomputeTop();
    notifyListeners();
    unawaited(_refresh());
  }

  void releaseSurface(String surfaceId) {
    if (_claims.remove(surfaceId) == null) return;
    _recomputeTop();
    if (_claims.isEmpty) {
      _releaseTimer?.cancel();
      _releaseTimer = Timer(releaseGrace, () {
        if (_claims.isEmpty) unawaited(_unload());
      });
    }
    notifyListeners();
  }

  void _recomputeTop() {
    String? best;
    int bestPriority = -1 << 30;
    int bestSeq = -1;
    _claims.forEach((String id, ({int priority, String videoId, int seq}) c) {
      if (c.priority > bestPriority ||
          (c.priority == bestPriority && c.seq > bestSeq)) {
        best = id;
        bestPriority = c.priority;
        bestSeq = c.seq;
      }
    });
    _topSurfaceId = best;
  }

  // -------------------------------------------------------------- quality

  /// Holds the picture at [height] from now on, or lets it choose with
  /// null. Remembered across sessions, like BitChord's.
  void setQuality(int? height) {
    _heldHeight = height;
    unawaited(_settings?.setMusicVideoQuality(height));
    final String? id = _loadedId;
    notifyListeners();
    if (id != null) unawaited(_reload(id));
  }

  /// Switches one video between picture and audio-only, by hand.
  void setAudioOnly(String videoId, bool on) {
    if (on) {
      _audioOnly.add(videoId);
    } else {
      _audioOnly.remove(videoId);
    }
    notifyListeners();
    if (on && _loadedId == videoId) {
      unawaited(_unload());
    } else if (!on) {
      unawaited(_refresh());
    }
  }

  bool isAudioOnly(String videoId) => _audioOnly.contains(videoId);

  /// The video's own sound, on the silent picture. It is off by default —
  /// the song's audio is what plays, and the picture is a second, mute
  /// player held to its clock. Turned on, the picture's track joins in at
  /// [videoSoundVolume]; the audio player is left exactly as it was, so the
  /// two can be balanced by ear rather than one silently taking over.
  bool get videoSoundMuted => _videoSoundMuted;
  double get videoSoundVolume => _videoSoundVolume;
  bool _videoSoundMuted = true;
  double _videoSoundVolume = 0.45;

  void setVideoSoundMuted(bool muted) {
    if (_videoSoundMuted == muted) return;
    _videoSoundMuted = muted;
    notifyListeners();
    unawaited(_applyVideoVolume());
  }

  /// How loudly the picture's own track plays, when it is unmuted: 0…1.
  void setVideoSoundVolume(double volume) {
    final double next = volume.clamp(0.0, 1.0);
    if ((next - _videoSoundVolume).abs() < 0.005) return;
    _videoSoundVolume = next;
    notifyListeners();
    unawaited(_applyVideoVolume());
  }

  Future<void> _applyVideoVolume() async {
    final VideoPlayerController? controller = _controller;
    if (controller == null) return;
    try {
      await controller.setVolume(_videoSoundMuted ? 0 : _videoSoundVolume);
    } catch (_) {
      // The controller went away mid-call; the next load re-applies it.
    }
  }

  Future<void> _reload(String videoId) async {
    await _unload();
    if (_claims.isNotEmpty && _playback?.current?.id == videoId) {
      await _load(videoId);
    }
  }

  // ----------------------------------------------------------------- load

  Future<int> _autoHeightCap() async {
    if (DateTime.now().difference(_networkTypeAt) >
        const Duration(minutes: 1)) {
      _networkType = await NativeBridge.networkType();
      _networkTypeAt = DateTime.now();
    }
    return _networkType == 'mobile' ? meteredHeight : autoHeight;
  }

  Future<void> _refresh() async {
    final PlaybackService? playback = _playback;
    if (playback == null) return;
    final Song? song = playback.current;
    final bool wanted = _claims.isNotEmpty &&
        song != null &&
        song.hasVideoPicture &&
        _showsPicture(song.id);
    if (!wanted) {
      if (_loadedId != null && _claims.isEmpty) return; // grace decides
      if (_loadedId != null) await _unload();
      return;
    }
    if (_loadedId == song.id && _controller != null) return;
    await _load(song.id);
  }

  Future<void> _load(String videoId) async {
    if (_loading) return;
    if (_noPicture.contains(videoId) || _audioOnly.contains(videoId)) return;
    final PlaybackService? playback = _playback;
    final SettingsService? settings = _settings;
    if (playback == null || settings == null) return;
    if (!settings.musicVideosEnabled || !_isForeground) return;
    _loading = true;
    try {
      _heldHeight = settings.musicVideoQuality;
      int cap = _heldHeight ?? await _autoHeightCap();
      if (_steppedDown.contains(videoId) && cap > meteredHeight) {
        cap = meteredHeight;
      }
      final ResolvedVideoStream stream = await playback.resolveVideoStream(
        VideoId(videoId),
        maxHeight: cap,
      );
      // Superseded while resolving (track moved on, surfaces went away).
      if (_playback?.current?.id != videoId || _claims.isEmpty) return;
      // A catalogue track's "video" is its cover held still; nothing to show.
      if (stream.aspect < ResolvedVideoStream.minVideoAspect) {
        _noPicture.add(videoId);
        return;
      }
      final VideoPlayerController controller = VideoPlayerController.networkUrl(
        stream.url,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _controller = controller;
      _loadedId = videoId;
      controller.addListener(_onControllerValue);
      await controller.initialize().timeout(const Duration(seconds: 20));
      if (!identical(_controller, controller)) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(_videoSoundMuted ? 0 : _videoSoundVolume);
      _aspect = stream.aspect;
      _heights = stream.heights;
      final Size size = controller.value.size;
      if (size.height > 0) {
        _activeHeight = size.height.round();
        _aspect = size.width / size.height;
      }
      final Duration start = playback.position + _seekLead;
      await controller.seekTo(start < Duration.zero ? Duration.zero : start);
      _markSeek();
      if (playback.isPlaying) await controller.play();
      await _setSpeed(controller, _clampSpeed(playback.speed));
      _shownVideoId = videoId;
      notifyListeners();
    } catch (error) {
      debugPrint('[MusicVideo] no picture for $videoId: $error');
      if ((_heldHeight ?? autoHeight) > meteredHeight &&
          !_steppedDown.contains(videoId)) {
        _steppedDown.add(videoId);
      }
      await _unload();
    } finally {
      _loading = false;
    }
  }

  Future<void> _unload() async {
    _loadedId = null;
    _shownVideoId = null;
    _heights = const <int>[];
    _activeHeight = null;
    final VideoPlayerController? controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onControllerValue);
      try {
        await controller.pause();
      } catch (_) {
        // Already disposed or never initialized — disposal is what matters.
      }
      await controller.dispose();
    }
    notifyListeners();
  }

  // ----------------------------------------------------------------- sync

  void _markSeek() {
    _lastSeekAt = DateTime.now();
    _seekStartedAt = _lastSeekAt;
  }

  double _clampSpeed(double speed) => speed.clamp(0.25, 2.0);

  Future<void> _setSpeed(VideoPlayerController controller, double speed) async {
    if ((controller.value.playbackSpeed - speed).abs() > 0.005) {
      await controller.setPlaybackSpeed(speed);
    }
  }

  Future<void> _seek(VideoPlayerController controller, Duration position) async {
    _markSeek();
    await controller.seekTo(position < Duration.zero ? Duration.zero : position);
  }

  /// Holds the picture to the audio: same play state, same rate, the same moment.
  Future<void> _sync() async {
    final PlaybackService? playback = _playback;
    if (playback == null) return;
    final Song? song = playback.current;
    final bool wanted = _claims.isNotEmpty &&
        song != null &&
        song.hasVideoPicture &&
        _showsPicture(song.id);

    if (!_isForeground) {
      // Screen off / app backgrounded: the picture pauses with the surface
      // it would draw to, and costs no data while nobody can see it.
      final VideoPlayerController? c = _controller;
      if (c != null && c.value.isInitialized && c.value.isPlaying) {
        unawaited(c.pause());
      }
      return;
    }
    if (!wanted) {
      if (_loadedId != null && _loadedId != song?.id) await _unload();
      return;
    }
    if (_loadedId != song.id) {
      await _refresh();
      return;
    }
    final VideoPlayerController? controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final double speed = playback.speed;
    final Duration audioPos = playback.position;
    final DateTime now = DateTime.now();

    if (!playback.isPlaying) {
      if (controller.value.isPlaying) await controller.pause();
      await _setSpeed(controller, _clampSpeed(speed));
      final int driftMs =
          controller.value.position.inMilliseconds - audioPos.inMilliseconds;
      // Paused: the exact frame, so a scrub shows where it lands.
      if (driftMs.abs() > 40 &&
          now.difference(_lastSeekAt) > const Duration(milliseconds: 120)) {
        await _seek(controller, audioPos);
      }
      return;
    }

    if (!controller.value.isPlaying && !controller.value.isBuffering) {
      await controller.play();
    }
    if (controller.value.isBuffering) return;

    final int driftMs =
        controller.value.position.inMilliseconds - audioPos.inMilliseconds;
    if (driftMs.abs() > seekDriftMs) {
      if (now.difference(_lastSeekAt) > seekCooldown) {
        await _seek(controller, audioPos + _seekLead);
      }
      return;
    }
    // Catch up (or wait) over about a second, rather than jumping.
    final double nudge = driftMs.abs() > ignoreDriftMs
        ? (-driftMs / 1000).clamp(-0.1, 0.1)
        : 0;
    await _setSpeed(controller, _clampSpeed(speed * (1 + nudge)));
  }

  void _onControllerValue() {
    final VideoPlayerController? controller = _controller;
    if (controller == null) return;
    final VideoPlayerValue value = controller.value;
    if (value.hasError) {
      debugPrint('[MusicVideo] playback failed: ${value.errorDescription}');
      unawaited(_unload());
      return;
    }
    bool changed = false;
    final Size size = value.size;
    if (size.height > 0 && size.width > 0) {
      final double aspect = size.width / size.height;
      if ((aspect - _aspect).abs() > 0.001) {
        _aspect = aspect;
        changed = true;
      }
      final int height = size.height.round();
      if (_activeHeight != height) {
        _activeHeight = height;
        changed = true;
      }
    }
    // A seek that has landed teaches the next one its lead time.
    if (_seekStartedAt != DateTime.fromMillisecondsSinceEpoch(0) &&
        value.isInitialized &&
        !value.isBuffering) {
      final int took = DateTime.now().difference(_seekStartedAt).inMilliseconds;
      final int lead = ((_seekLead.inMilliseconds + took) ~/ 2).clamp(0, 1500);
      _seekLead = Duration(milliseconds: lead);
      _seekStartedAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _releaseTimer?.cancel();
    _claims.clear();
    final VideoPlayerController? controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onControllerValue);
      unawaited(controller.dispose());
    }
    super.dispose();
  }
}
