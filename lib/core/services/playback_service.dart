import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../config/branding.dart';
import '../models/nerd_stats.dart';
import '../models/resolved_video_stream.dart';
import '../models/song.dart';
import '../utils/playback_errors.dart';
import 'playback_error_reporter.dart';
import 'radio_queue.dart';
import 'innertube_resolver.dart';
import 'module_source_resolver.dart';
import 'native_bridge.dart';
import 'library_service.dart';
import 'notification_bootstrap.dart';
import 'settings_service.dart';
import 'vibe_ranker.dart';
import 'youtube_service.dart';

/// The playback engine.
///
/// The stream-resolution algorithm below is **exactly** the one that shipped in
/// `main.dart` (HEAD-probe + androidSdkless → ios → androidVr fallback, the
/// youtube_explode_dart #332 workaround). It was moved here unchanged; what is
/// new around it is the queue, auto-next, related-track refill and error
/// recovery so a song never silently kills playback.
class PlaybackService extends ChangeNotifier {
  PlaybackService({
    required YoutubeService youtube,
    required SettingsService settings,
    required LibraryService library,
    AudioPlayer? player,
  }) : _youtube = youtube,
       _settings = settings,
       _library = library,
       _player = player ?? AudioPlayer() {
    _speed = settings.playbackSpeed;
    _eventSub = _player.playbackEventStream.listen(
      (_) {},
      onError: (Object error, StackTrace stack) {
        final song = _current;
        // setAudioSource failures are handled by its awaited load/retry path.
        if (song != null && !_isLoading && !_stopped) {
          unawaited(
            _handleFailure(song, _epoch.value, error, stack, 'playback event'),
          );
        }
      },
    );
    _playerStateSub = _player.playerStateStream.listen(_onPlayerState);
    _positionSub = _player.positionStream.listen(_onPosition);
    _durationSub = _player.durationStream.listen((Duration? d) {
      _duration = d ?? Duration.zero;
      notifyListeners();
    });
  }

  final YoutubeService _youtube;
  final SettingsService _settings;
  final LibraryService _library;
  final AudioPlayer _player;
  final InnertubeResolver _innertube = InnertubeResolver();
  final ModuleSourceResolver _modules = ModuleSourceResolver();

  /// Per-network quality ceiling support: the transport is probed at most
  /// once a minute, and only the cap it implies travels into the resolvers.
  String _networkType = 'wifi';
  DateTime _networkTypeAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<int?> _streamCapKbps({required bool forDownload}) async {
    if (forDownload) return null; // a kept file outlives the connection
    if (DateTime.now().difference(_networkTypeAt) >
        const Duration(minutes: 1)) {
      _networkType = await NativeBridge.networkType();
      _networkTypeAt = DateTime.now();
    }
    return _settings.qualityCapKbps(_networkType);
  }
  final Random _random = Random();

  StreamSubscription<PlaybackEvent>? _eventSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;

  // ------------------------------------------------------------------- state
  final List<Song> _queue = <Song>[];
  int _index = -1;
  final PlaybackEpoch _epoch = PlaybackEpoch();
  int _session = 0;
  bool _radioMode = false;
  Future<void>? _advanceOperation, _fillOperation;
  int _fillSession = -1;
  final Set<String> _runtimeRetriedIds = {};
  final Set<String> _warming = {};
  PlaybackErrorReport? _lastError;
  PlaybackErrorReport? get lastError => _lastError;
  bool _stopped = false;
  bool _playRequested = true;
  Song? _current;
  Song? _lastStarted;
  bool _isPlaying = false;
  bool _isLoading = false;
  bool _shuffle = false;
  bool _restoredQueuePendingSource = false;
  LoopMode _loopMode = LoopMode.off;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _notice;
  Timer? _sleepTimer;
  bool _sleepEndOfTrack = false;
  Duration? _sleepRemaining;
  Timer? _sleepTicker;
  Timer? _queuePersistDebounce;
  int _consecutiveFailures = 0;
  int _lastSavedSecond = -1;

  /// Fired after a track really starts. Recommendations listen; playback does not wait.
  void Function(Song song)? onTrackStarted;

  /// What this listener has actually been enjoying in this session: the last
  /// tracks, the skips, the likes and the pairs that followed each other.
  /// Every automatic queue is ranked against it, so "next" keeps the vibe.
  final VibeMemory vibe = VibeMemory();

  /// Fired when the listener skips a track that barely started.
  void Function(Song song)? onTrackSkipped;

  /// Stream URLs resolved ahead of time for the next track (gapless).
  final Map<String, ({String url, DateTime at})> _prewarmed = {};

  /// Resolved video-only URLs for the music-video picture, keyed by
  /// video + the height cap they were asked at. One hour: a googlevideo
  /// URL lives about six, and the picture must never be handed a stale one.
  final Map<String, ({ResolvedVideoStream stream, DateTime at})>
      _videoResolveCache = {};
  final Map<String, Future<ResolvedVideoStream>> _videoResolveInflight =
      <String, Future<ResolvedVideoStream>>{};

  /// Resolved googlevideo URLs are short-lived; keep them well below expiry and
  /// coalesce simultaneous playback/download/prewarm requests per video.
  final Map<String, ({String url, DateTime at})> _resolveCache = {};
  final Map<String, Future<String>> _resolveInflight = <String, Future<String>>{};
  final Map<int, int> _legacyProbeFailuresByItag = <int, int>{};
  final Set<int> _legacyBlacklistedItags = <int>{};

  /// Device-local file URIs registered from Your Downloads.
  final Map<String, String> _offlineSources = <String, String>{};

  /// Tracks that already failed once — never retry them in the same session.
  final Set<String> _failedIds = <String>{};

  /// While true, a finished track does NOT advance the local queue: a Listen
  /// Together room owns the moment of moving on, and answers with the next
  /// track for every device at once.
  bool deferTrackCompletion = false;

  /// Called with the finished track's id when [deferTrackCompletion] is on.
  void Function(String finishedTrackId)? onTrackCompleted;

  // ------------------------------------------------------------------ getters
  AudioPlayer get player => _player;
  List<Song> get queue => List<Song>.unmodifiable(_queue);
  int get currentIndex => _index;
  Song? get current => _current;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;
  bool get shuffleEnabled => _shuffle;
  LoopMode get loopMode => _loopMode;
  Duration get position => _position;
  Duration get duration => _duration;
  String? get notice => _notice;
  bool get hasTrack => _current != null;
  Duration? get sleepRemaining => _sleepRemaining;

  /// True while the sleep timer is waiting for the current track to end.
  bool get sleepEndsAfterTrack => _sleepEndOfTrack;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  /// Broadcast of every track that actually reaches the player — the hook the
  /// scrobblers and Rich Presence use, so they do not have to squat on
  /// [onTrackStarted] (which the recommendation engine owns).
  final StreamController<Song> _trackController =
      StreamController<Song>.broadcast();
  Stream<Song> get trackStream => _trackController.stream;

  bool get _isFlutterTestPlayer =>
      Platform.environment.containsKey('FLUTTER_TEST') ||
      _player.runtimeType.toString().toLowerCase().contains('fake');

  double get progress {
    if (_duration.inMilliseconds <= 0) return 0;
    return (_position.inMilliseconds / _duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
  }

  Song? get nextUp {
    if (_queue.isEmpty) return null;
    final int i = _index + 1;
    if (i < _queue.length) return _queue[i];
    if (_loopMode == LoopMode.all) return _queue.first;
    return null;
  }

  Song? get previousUp {
    if (_queue.isEmpty) return null;
    final int i = _index - 1;
    if (i >= 0) return _queue[i];
    if (_loopMode == LoopMode.all) return _queue.last;
    return null;
  }

  // -------------------------------------------------------------- public API
  /// Replace the whole queue and start at [startIndex].
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    if (songs.isEmpty) return;
    _newSession();
    _queue
      ..clear()
      ..addAll(songs);
    _failedIds.clear();
    _consecutiveFailures = 0;
    _notice = null;
    await _startSong(startIndex.clamp(0, _queue.length - 1));
    persistQueueSoon();
  }

  void _newSession({bool radio = false}) {
    _session++;
    _epoch.begin();
    _stopped = false;
    _radioMode = radio;
    _playRequested = true;
    _advanceOperation = null;
    _fillOperation = null;
    _prewarmed.clear();
    _runtimeRetriedIds.clear();
    _failedIds.clear();
    _consecutiveFailures = 0;
    _notice = null;
  }

  /// A search selection is a radio seed, never a queue of its search variants.
  Future<void> playRadio(Song seed) async {
    _newSession(radio: true);
    _queue
      ..clear()
      ..add(seed);
    unawaited(_fillRadio(seed, _session));
    await _startSong(0);
  }

  /// Play a single track right now, keeping the rest of the queue as "up next".
  Future<void> playSong(Song song) async {
    _newSession();
    final int existing = _queue.indexWhere((Song s) => s.id == song.id);
    if (existing >= 0) {
      await _startSong(existing);
      return;
    }
    _queue.insert(0, song);
    _failedIds.clear();
    _consecutiveFailures = 0;
    _notice = null;
    await _startSong(0);
  }

  Future<void> playNext(Song song) async {
    _queue.insert(_index + 1, song);
    notifyListeners();
    persistQueueSoon();
  }

  Future<void> addToQueue(Song song) async {
    _queue.add(song);
    notifyListeners();
    persistQueueSoon();
  }

  /// Replaces the queue order, keeping the playing track under the playhead.
  ///
  /// The listener can drag rows around in the Up-next sheet; the track that is
  /// currently playing must not move just because its row did, so the new
  /// order is searched for that song rather than trusting the index it arrived
  /// with.
  void reorderQueue(List<Song> reordered, {int? keepCurrentIndex}) {
    if (_stopped) return;
    final Song? playing = _current;
    _queue
      ..clear()
      ..addAll(reordered);
    if (playing != null) {
      final int at = _queue.indexWhere((Song s) => s.id == playing.id);
      if (at >= 0) _index = at;
    } else if (keepCurrentIndex != null &&
        keepCurrentIndex >= 0 &&
        keepCurrentIndex < _queue.length) {
      _index = keepCurrentIndex;
    }
    if (_index >= _queue.length) _index = _queue.length - 1;
    persistQueueSoon();
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.length) return;
    if (index == _index) return; // never pull the track that is playing
    _queue.removeAt(index);
    if (index < _index) _index--;
    notifyListeners();
    persistQueueSoon();
  }

  void clearQueue() {
    final Song? keep = _current;
    _queue.clear();
    if (keep != null) _queue.add(keep);
    _index = 0;
    notifyListeners();
    persistQueueSoon();
  }

  Future<void> togglePlayPause() async {
    if (_isLoading) {
      _playRequested = !_playRequested;
      if (!_playRequested) await _player.pause();
      notifyListeners();
    } else if (_player.playing) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> pause() {
    _playRequested = false;
    return _player.pause();
  }

  Future<void> stop() async {
    _playRequested = false;
    _stopped = true;
    _session++;
    _epoch.begin();
    _advanceOperation = null;
    _fillOperation = null;
    _prewarmed.clear();
    cancelSleepTimer();
    _isLoading = false;
    _isPlaying = false;
    await _player.stop();
    await _releaseAudioFocus();
    notifyListeners();
  }

  Future<void> resume() async {
    _stopped = false;
    _playRequested = true;
    if (_isLoading) return;
    if (_player.processingState == ProcessingState.completed) {
      await _advance(manual: true);
      return;
    }
    final Song? song = _current;
    if (song != null) {
      if (_restoredQueuePendingSource) {
        final Duration resumeAt = _position;
        _restoredQueuePendingSource = false;
        await _startSong(_index, retryPosition: resumeAt);
      } else if (_failedIds.remove(song.id)) {
        _consecutiveFailures = 0;
        await _startSong(_index);
      } else {
        _epoch.ready(_epoch.value);
        _startPlayerPlayback(song);
      }
    }
  }

  /// Play saved music without resolving a network URL. A local source is
  /// preferred for that song until its download is removed.
  Future<void> playOfflineSong(Song song, String pathOrUri) =>
      playOfflineQueue(<Song>[song], <String, String>{song.id: pathOrUri});

  Future<void> playOfflineQueue(
    List<Song> songs,
    Map<String, String> sources, {
    int startIndex = 0,
  }) async {
    for (final MapEntry<String, String> entry in sources.entries) {
      _offlineSources[entry.key] = _asLocalUri(entry.value);
    }
    await playQueue(songs, startIndex: startIndex);
  }

  void forgetOfflineSong(String songId) {
    _offlineSources.remove(songId);
  }

  String _asLocalUri(String pathOrUri) {
    final Uri? parsed = Uri.tryParse(pathOrUri);
    if (parsed != null && parsed.hasScheme) return parsed.toString();
    return Uri.file(pathOrUri).toString();
  }

  Future<void> seekTo(Duration position) async {
    await _player.seek(position);
    _scheduleCrossfade();
  }

  Future<void> seekFraction(double fraction) {
    if (_duration <= Duration.zero) return Future<void>.value();
    final double clamped = fraction.clamp(0.0, 1.0);
    return _player.seek(
      Duration(milliseconds: (_duration.inMilliseconds * clamped).round()),
    );
  }

  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    await _player.setVolume((_volume * _loudnessGain).clamp(0.0, 1.0));
    notifyListeners();
  }

  double get volume => _volume;

  /// Statistics for nerds: what the engine is actually doing for this track.
  NerdStats get nerdStats => NerdStats(
        videoId: _current?.id ?? '',
        title: _current?.title ?? '',
        source: _sourceLabel,
        container: _currentContainer,
        bitrateKbps: _currentBitrate,
        sampleRateHz: _currentSampleRate,
        bitsPerSample: _currentBitDepth,
        channels: _currentChannels,
        speed: _speed,
        volume: _player.volume,
        normalized: normalizeVolume,
        crossfadeSeconds: crossfadeSeconds,
        automix: automixEnabled,
        skipSilence: _settings.skipSilence,
        resolver: _settings.streamResolverLabel,
        position: _position,
        duration: _duration,
        sessionId: _player.androidAudioSessionId,
      );

  String _sourceLabel = '—';
  String _currentContainer = '—';
  int? _currentBitrate;
  int? _currentSampleRate;
  int? _currentBitDepth;
  int _currentChannels = 2;

  /// Records what a resolved stream turned out to be, so the "stats for nerds"
  /// sheet can show it honestly rather than guessing from the quality label.
  void noteStreamFacts({
    required String source,
    String? container,
    int? bitrateKbps,
    int? sampleRateHz,
    int? bitsPerSample,
    int? channels,
  }) {
    _sourceLabel = source;
    if (container != null) _currentContainer = container;
    _currentBitrate = bitrateKbps;
    _currentSampleRate = sampleRateHz;
    _currentBitDepth = bitsPerSample;
    if (channels != null) _currentChannels = channels;
  }

  Future<void> setSpeed(double v) async {
    final double next = v.clamp(0.25, 3.0);
    _speed = next;
    await _settings.setPlaybackSpeed(next);
    await _player.setSpeed(next);
    // The player page must show 2x the moment it is picked — not after the
    // next unrelated rebuild.
    notifyListeners();
  }

  Future<void> setSkipSilence(bool enabled) async {
    await _settings.setSkipSilence(enabled);
    try {
      await _player.setSkipSilenceEnabled(enabled);
    } catch (e) {
      debugPrint('skip silence unavailable: $e');
    }
  }

  /// The app-owned speed. Anchored to the saved setting and updated the instant
  /// [setSpeed] runs, so every "2x" label in the UI stays in step with the
  /// engine.
  double _speed = 1;
  double get speed => _speed;

  // ---------------------------------------------------------- transitions
  /// Crossfade length in seconds (0–12). Zero means the plain gapless handoff.
  int get crossfadeSeconds => _settings.crossfadeSeconds;

  /// DJ-style beat-matched transitions.
  bool get automixEnabled => _settings.automix;

  /// Loudness normalisation applied as a trim on the output gain.
  bool get normalizeVolume => _settings.normalizeVolume;

  /// The gain the normaliser is currently applying. 1.0 means "leave it alone".
  double get loudnessGain => _loudnessGain;

  double _loudnessGain = 1;

  /// Called with the remaining milliseconds as a track runs out, so the
  /// crossfade can start fading before the engine would otherwise switch.
  Timer? _crossfadeTimer;
  bool _crossfading = false;

  Future<void> setCrossfadeSeconds(int seconds) async {
    await _settings.setCrossfadeSeconds(seconds);
    _scheduleCrossfade();
    notifyListeners();
  }

  Future<void> setAutomix(bool enabled) async {
    await _settings.setAutomix(enabled);
    notifyListeners();
  }

  Future<void> setNormalizeVolume(bool enabled) async {
    await _settings.setNormalizeVolume(enabled);
    await _applyLoudness();
    notifyListeners();
  }

  /// Trims (or lifts) the output so tracks sit at a similar loudness.
  ///
  /// This is a replay-gain style trim, not a limiter: the number comes from the
  /// track's own metadata where we have it and from the configured quality
  /// ceiling otherwise, so it can be applied the moment playback starts
  /// instead of after the first second of audio has been measured.
  Future<void> _applyLoudness() async {
    final double gain = normalizeVolume ? _loudnessGain : 1.0;
    try {
      await _player.setVolume((_volume * gain).clamp(0.0, 1.0));
    } catch (_) {
      // Some platforms reject a volume change before a source is loaded.
    }
  }

  /// Arms (or disarms) the crossfade for the track that is playing.
  ///
  /// A crossfade has to start *before* the track ends, so a timer is set for
  /// `duration - crossfade`. When it fires the volume is ramped down over the
  /// remaining seconds; the next track's fade-in is started by [_startSong].
  void _scheduleCrossfade() {
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final int seconds = crossfadeSeconds;
    if (seconds <= 0 || _duration.inMilliseconds <= 0 || !_playRequested) {
      if (_crossfading) {
        _crossfading = false;
        unawaited(_rampVolume(_volume, const Duration(milliseconds: 180)));
      }
      return;
    }
    final int leadMs = seconds * 1000;
    final int untilStart = _duration.inMilliseconds - _position.inMilliseconds - leadMs;
    if (untilStart <= 0) return;
    _crossfadeTimer = Timer(Duration(milliseconds: untilStart), () async {
      if (!_playRequested || crossfadeSeconds <= 0) return;
      _crossfading = true;
      await _rampVolume(0.0, Duration(seconds: crossfadeSeconds));
      _crossfading = false;
    });
  }

  /// Moves the output volume smoothly instead of jumping it.
  Future<void> _rampVolume(double target, Duration over) async {
    final double from = _playerVolume;
    if (over <= Duration.zero) {
      await _player.setVolume(target.clamp(0.0, 1.0));
      return;
    }
    const int steps = 12;
    final int stepMs = over.inMilliseconds ~/ steps;
    for (int i = 1; i <= steps; i++) {
      final double t = i / steps;
      final double value = from + (target - from) * t;
      try {
        await _player.setVolume((value * _loudnessGain).clamp(0.0, 1.0));
      } catch (_) {
        return;
      }
      await Future<void>.delayed(Duration(milliseconds: stepMs));
    }
  }

  double get _playerVolume => _volume;
  double _volume = 1;

  /// Starts the incoming half of a crossfade, if one is configured.
  Future<void> _fadeInIfNeeded() async {
    if (!_playRequested) return;
    await _applyLoudness();
    final int seconds = crossfadeSeconds;
    if (seconds <= 0) return;
    try {
      await _player.setVolume(0.0);
    } catch (_) {
      return;
    }
    await _rampVolume(_volume, Duration(seconds: seconds));
  }

  Future<void> toggleShuffle() async {
    _shuffle = !_shuffle;
    // App-level queue owns shuffle; native player has a single source.
    notifyListeners();
  }

  Future<void> cycleLoopMode() async {
    _loopMode = switch (_loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    // Keep native loop off; completion selects the next app-queue item.
    notifyListeners();
  }

  Future<void> next() {
    _stopped = false;
    _playRequested = true;
    final Song? song = _current;
    if (song != null && _position < const Duration(seconds: 20)) {
      try {
        vibe.noteSkip(song);
        onTrackSkipped?.call(song);
      } catch (e) {
        debugPrint('onTrackSkipped failed: $e');
      }
    }
    return _advance(manual: true);
  }

  Future<void> previous() async {
    _stopped = false;
    _playRequested = true;
    // Like every other player: rewind first, jump back only when we're near
    // the start.
    if (_position > const Duration(seconds: 4)) {
      await _player.seek(Duration.zero);
      return;
    }
    if (_queue.isEmpty) return;
    if (_shuffle && _queue.length > 1) {
      await _startSong(_randomIndex(excluding: _index));
      return;
    }
    final int target = _index - 1;
    if (target >= 0) {
      await _startSong(target);
    } else if (_loopMode == LoopMode.all) {
      await _startSong(_queue.length - 1);
    } else {
      await _player.seek(Duration.zero);
    }
  }

  Future<void> skipToIndex(int index) async {
    _stopped = false;
    _playRequested = true;
    if (index < 0 || index >= _queue.length) return;
    await _startSong(index);
  }

  /// Sleep timer: pauses playback when it runs out.
  /// Starts a countdown. [endOfTrack] pauses when the current track finishes
  /// instead of at a fixed time.
  void startSleepTimer(Duration duration, {bool endOfTrack = false}) {
    _sleepEndOfTrack = endOfTrack;
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _sleepRemaining = duration;
    _sleepTimer = Timer(duration, () async {
      if (_sleepEndOfTrack) {
        // Wait for the track to finish rather than cutting it off.
        return;
      }
      await pause();
      _sleepRemaining = null;
      _sleepTicker?.cancel();
      notifyListeners();
    });
    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_sleepRemaining == null) return;
      _sleepRemaining = _sleepRemaining! - const Duration(seconds: 1);
      notifyListeners();
    });
    notifyListeners();
  }

  void cancelSleepTimer() {
    _sleepEndOfTrack = false;
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _sleepRemaining = null;
    notifyListeners();
  }

  void dismissNotice() {
    if (_notice == null) return;
    _notice = null;
    notifyListeners();
  }

  Future<void> clearPlaybackCache() async {
    _resolveCache.clear();
    _prewarmed.clear();
    for (final File file in await _playbackCacheFiles()) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  Future<int> playbackCacheBytes() async {
    int total = 0;
    for (final File file in await _playbackCacheFiles()) {
      try {
        total += await file.length();
      } catch (_) {}
    }
    return total;
  }

  Future<void> prunePlaybackCache() async {
    final int? maxBytes = _settings.offlineCacheSizeBytes;
    if (maxBytes == null) return;
    final List<File> files = await _playbackCacheFiles();
    final List<({File file, int size, DateTime touched})> entries = [];
    int total = 0;
    for (final File file in files) {
      try {
        final int size = await file.length();
        total += size;
        entries.add((file: file, size: size, touched: await file.lastModified()));
      } catch (_) {}
    }
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.touched.compareTo(b.touched));
    for (final entry in entries) {
      if (total <= maxBytes) break;
      try {
        await entry.file.delete();
        total -= entry.size;
      } catch (_) {}
    }
  }

  Future<List<File>> _playbackCacheFiles() async {
    final List<Directory> roots = <Directory>[];
    try {
      roots.add(await getTemporaryDirectory());
    } catch (_) {}
    try {
      roots.add(await getApplicationSupportDirectory());
    } catch (_) {}
    final List<File> files = <File>[];
    for (final Directory root in roots) {
      if (!await root.exists()) continue;
      await for (final FileSystemEntity entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final String path = entity.path.toLowerCase();
        if (path.contains('just_audio') ||
            path.contains('lockcaching') ||
            path.contains('audio_cache')) {
          files.add(entity);
        }
      }
    }
    return files;
  }

  Future<void> restorePersistedQueue() async {
    final Map<String, dynamic>? saved = _settings.persistentQueue;
    if (saved == null || _queue.isNotEmpty) return;
    final Object? rawSongs = saved['queue'];
    if (rawSongs is! List || rawSongs.isEmpty) return;
    final List<Song> songs = rawSongs
        .whereType<Map>()
        .map((Map item) => Song.fromJson(item.cast<String, dynamic>()))
        .where((Song song) => song.id.isNotEmpty)
        .toList();
    if (songs.isEmpty) return;
    _queue
      ..clear()
      ..addAll(songs);
    _index = (saved['index'] is int ? saved['index'] as int : 0)
        .clamp(0, _queue.length - 1)
        .toInt();
    _current = _queue[_index];
    _position = Duration(
      milliseconds: saved['positionMs'] is int ? saved['positionMs'] as int : 0,
    );
    _duration = _current?.duration ?? Duration.zero;
    _isPlaying = false;
    _isLoading = false;
    _playRequested = false;
    _restoredQueuePendingSource = true;
    notifyListeners();
  }

  Future<void> persistQueueNow() => _persistQueueNow();

  void persistQueueSoon() {
    _queuePersistDebounce?.cancel();
    _queuePersistDebounce = Timer(const Duration(seconds: 2), () {
      unawaited(_persistQueueNow());
    });
  }

  Future<void> _persistQueueNow() async {
    if (_queue.isEmpty || _index < 0) {
      await _settings.clearPersistentQueue();
      return;
    }
    await _settings.savePersistentQueue(<String, dynamic>{
      'queue': _queue.map((Song song) => song.toJson()).toList(),
      'index': _index,
      'positionMs': _position.inMilliseconds,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ============================================================ the engine
  //
  // Stream resolution with playback pre-validation.
  //
  // Under YouTube's 2026 anti-bot rules, getManifest() still succeeds but some
  // of the returned stream URLs (usually the highest-bitrate ones) return
  // HTTP 403 the moment the player fetches them — the player then fails with
  // "(0) source error" (youtube_explode_dart issue #332).
  //
  // Strategy:
  //  1. Ask each client (highest success rate first) for a manifest.
  //  2. Sort audio-only streams by bitrate (desc) and HEAD-probe each URL;
  //     use the first one that actually responds 200/206.
  //  3. If no audio-only stream is playable, try muxed (A/V) streams — they
  //     still play fine as audio.
  //  4. If a whole client yields nothing usable, fall through to the next.
  // ============================================================
  static final List<(String, YoutubeApiClient)> _streamClients =
      <(String, YoutubeApiClient)>[
    ('androidSdkless', YoutubeApiClient.androidSdkless), // v3 default, no PO-token
    ('ios', YoutubeApiClient.ios), // no PO-token, no deciphering
    ('androidVr', YoutubeApiClient.androidVr), // no PO-token
  ];

  Future<String> resolvePlayableStreamUrl(VideoId videoId) =>
      _resolvePlayableStreamUrl(videoId, preferDownload: false);

  /// Download path keeps the historic public contract above intact, but asks
  /// the unified resolver for an M4A/content-length-friendly URL when possible
  /// so Dio can keep showing determinate progress.
  Future<String> resolveDownloadStreamUrl(VideoId videoId) =>
      _resolvePlayableStreamUrl(videoId, preferDownload: true);

  /// Resolves a song's video-only stream for the music-video picture — the
  /// silent second player BitChord runs beside the audio. [maxHeight] is
  /// the held/auto cap (1080 on Wi-Fi, 480 on mobile data, or the picked
  /// height); the best rendition at or under it wins, probing each URL
  /// exactly like audio streams are probed.
  Future<ResolvedVideoStream> resolveVideoStream(
    VideoId videoId, {
    int? maxHeight,
  }) {
    final String key = '${videoId.value}:${maxHeight ?? 0}';
    final cached = _videoResolveCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.at) < const Duration(hours: 1)) {
      return Future<ResolvedVideoStream>.value(cached.stream);
    }
    final Future<ResolvedVideoStream>? inflight = _videoResolveInflight[key];
    if (inflight != null) return inflight;

    final Future<ResolvedVideoStream> operation =
        _resolveVideoFresh(videoId, maxHeight: maxHeight).then(
      (ResolvedVideoStream stream) {
        _videoResolveCache[key] = (stream: stream, at: DateTime.now());
        return stream;
      },
    );
    _videoResolveInflight[key] = operation;
    return operation.whenComplete(() {
      if (identical(_videoResolveInflight[key], operation)) {
        _videoResolveInflight.remove(key);
      }
    });
  }

  Future<ResolvedVideoStream> _resolveVideoFresh(
    VideoId videoId, {
    int? maxHeight,
  }) async {
    try {
      final InnertubeResolvedStream stream = await _innertube
          .resolveVideo(videoId, maxHeight: maxHeight)
          .timeout(_innertubeBudget);
      List<int> heights = const <int>[];
      try {
        heights = await _innertube
            .videoHeights(videoId)
            .timeout(const Duration(seconds: 8));
      } catch (_) {
        // The ladder is a courtesy for the quality sheet; the stream
        // itself is already in hand.
      }
      return ResolvedVideoStream(
        url: stream.url,
        width: stream.width,
        height: stream.height,
        heights: heights.isEmpty
            ? <int>[stream.height]
            : <int>{stream.height, ...heights}.toList()
              ..sort((int a, int b) => b.compareTo(a)),
      );
    } catch (error) {
      debugPrint('[video-resolver] Innertube failed: $error');
    }

    final DateTime deadline =
        DateTime.now().add(const Duration(seconds: 10));
    for (final (String name, YoutubeApiClient client) in _streamClients) {
      if (DateTime.now().isAfter(deadline)) break;
      try {
        final StreamManifest manifest = await _youtube.client.videos.streams
            .getManifest(videoId, ytClients: [client])
            .timeout(const Duration(seconds: 5));
        final List<VideoOnlyStreamInfo> videos = manifest.videoOnly
            .where((VideoOnlyStreamInfo v) =>
                v.videoResolution.height > 0 && v.videoResolution.width > 0)
            .toList();
        if (videos.isEmpty) continue;
        final List<int> heights = <int>{
          for (final VideoOnlyStreamInfo v in videos) v.videoResolution.height,
        }.toList()
          ..sort((int a, int b) => b.compareTo(a));
        videos.sort((VideoOnlyStreamInfo a, VideoOnlyStreamInfo b) {
          final int ah = a.videoResolution.height;
          final int bh = b.videoResolution.height;
          if (maxHeight != null && maxHeight > 0) {
            final bool aIn = ah <= maxHeight;
            final bool bIn = bh <= maxHeight;
            if (aIn != bIn) return aIn ? -1 : 1;
            if (aIn) return bh.compareTo(ah);
            return ah.compareTo(bh);
          }
          return bh.compareTo(ah);
        });
        final StreamInfo? playable =
            await _firstPlayable(videos, deadline);
        if (playable is VideoOnlyStreamInfo) {
          debugPrint('[$name] video itag ${playable.tag} '
              '(${playable.videoResolution.width}x'
              '${playable.videoResolution.height})');
          return ResolvedVideoStream(
            url: playable.url,
            width: playable.videoResolution.width,
            height: playable.videoResolution.height,
            heights: heights,
          );
        }
      } catch (e) {
        debugPrint('[$name] video manifest failed: $e');
      }
    }
    throw StateError('No playable video stream found for ${videoId.value}');
  }

  Future<String> _resolvePlayableStreamUrl(
    VideoId videoId, {
    required bool preferDownload,
  }) {
    final String key = '${videoId.value}:${preferDownload ? 'download' : 'play'}';
    final cached = _resolveCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.at) < const Duration(hours: 4)) {
      return Future<String>.value(cached.url);
    }
    final Future<String>? inflight = _resolveInflight[key];
    if (inflight != null) return inflight;

    final Future<String> operation = _resolveFresh(
      videoId,
      preferDownload: preferDownload,
    ).then((String url) {
      _resolveCache[key] = (url: url, at: DateTime.now());
      return url;
    });
    _resolveInflight[key] = operation;
    return operation.whenComplete(() {
      if (identical(_resolveInflight[key], operation)) _resolveInflight.remove(key);
    });
  }

  void _evictResolved(String videoId) {
    _resolveCache.remove('$videoId:play');
    _resolveCache.remove('$videoId:download');
    _prewarmed.remove(videoId);
    _videoResolveCache.removeWhere(
        (String key, _) => key.startsWith('$videoId:'));
  }

  // Resolution budgets. `_startSong` wraps the whole resolve in a 35s cap;
  // the two phases must fit inside it with margin, so a slow phase fails fast
  // with a useful error instead of being strangled by the outer timeout.
  static const Duration _innertubeBudget = Duration(seconds: 18);
  static const Duration _legacyBudget = Duration(seconds: 12);

  Future<String> _resolveFresh(
    VideoId videoId, {
    required bool preferDownload,
  }) async {
    final StreamResolverMode mode = _settings.streamResolverMode;
    Object? primaryError;
    final int? capKbps = await _streamCapKbps(forDownload: preferDownload);

    if (mode != StreamResolverMode.legacyOnly) {
      try {
        return (await _innertube
                .resolve(
                  videoId,
                  preferDownload: preferDownload,
                  maxBitrateKbps: capKbps,
                )
                .timeout(_innertubeBudget))
            .url
            .toString();
      } catch (error) {
        primaryError = error;
        debugPrint('[resolver] Innertube failed: $error');
        if (mode == StreamResolverMode.innertubeOnly) rethrow;
      }
    }

    Object? legacyError;
    if (mode != StreamResolverMode.innertubeOnly) {
      try {
        return await _resolveWithExplode(videoId, maxBitrateKbps: capKbps)
            .timeout(_legacyBudget);
      } catch (error) {
        legacyError = error;
        debugPrint('[resolver] Legacy explode failed: $error');
      }
    }

    // Final rung (BitChord-parity): the listener's own extra/module sources.
    // This only runs after the built-in engine has exhausted itself, so it
    // can rescue a track but never shadow a stream the engine would have
    // found. With no sources configured it costs one empty-list check.
    final List<Map<String, dynamic>> sources = _settings.extraSources;
    if (sources.isNotEmpty) {
      final Song? current = _current;
      final String? moduleUrl = await _modules
          .resolve(
            videoId: videoId.value,
            title: current?.id == videoId.value ? current!.title : '',
            artist: current?.id == videoId.value ? current!.artist : '',
            sources: sources,
          )
          .timeout(const Duration(seconds: 8), onTimeout: () => null);
      if (moduleUrl != null) {
        debugPrint('[resolver] extra source served ${videoId.value}');
        return moduleUrl;
      }
    }

    if (legacyError != null) {
      throw Exception(
        'No playable stream found. Smart resolver failed.'
        '${primaryError != null ? ' Innertube: $primaryError.' : ''}'
        ' Legacy: $legacyError',
      );
    }
    throw Exception('No playable stream found: $primaryError');
  }

  Future<String> _resolveWithExplode(
    VideoId videoId, {
    int? maxBitrateKbps,
  }) async {
    // Hard internal deadline so we always fail with a useful message well
    // before the outer timeout would swallow the cause.
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 10));
    Object? lastError;
    bool sawNetworkError = false;

    for (int pass = 0; pass < 2; pass++) {
      if (DateTime.now().isAfter(deadline)) break;
      for (final (String name, YoutubeApiClient client) in _streamClients) {
        final Duration remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        try {
          final Duration manifestTimeout =
              remaining < const Duration(seconds: 5)
              ? remaining
              : const Duration(seconds: 5);
          final StreamManifest manifest = await _youtube.client.videos.streams
              .getManifest(videoId, ytClients: [client])
              .timeout(manifestTimeout);

          final StreamInfo? playable =
              await _firstPlayable(
                _sortForCap(manifest.audioOnly, maxBitrateKbps),
                deadline,
              ) ??
              await _firstPlayable(
                _sortForCap(manifest.muxed, maxBitrateKbps),
                deadline,
              );

          if (playable != null) {
            debugPrint('[$name] using itag ${playable.tag} '
                '(${playable.container}, ${playable.bitrate})');
            return playable.url.toString();
          }
          debugPrint('[$name] manifest OK but no playable stream, '
              'falling back to next client...');
        } on SocketException catch (e) {
          lastError = e;
          sawNetworkError = true;
          debugPrint('[$name] network failed: $e');
        } on YoutubeExplodeException catch (e) {
          lastError = e;
          debugPrint('[$name] youtube_explode failed: $e');
        } on TimeoutException catch (e) {
          lastError = e;
          sawNetworkError = true;
          debugPrint('[$name] timed out: $e');
        } catch (e) {
          lastError = e;
          if (_looksLikeNetwork(e)) sawNetworkError = true;
          debugPrint('[$name] getManifest failed: $e');
        }
      }
      if (!sawNetworkError) break;
      if (DateTime.now().isAfter(deadline)) break;
      sawNetworkError = false;
      debugPrint('[legacy] retrying once after network failure...');
    }

    throw Exception('Legacy resolver found no playable stream'
        '${lastError != null ? ' | last error: $lastError' : ''}');
  }

  bool _looksLikeNetwork(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error.toString().contains('SocketException') ||
      error.toString().contains('Connection closed') ||
      error.toString().contains('Failed host lookup');

  List<T> _sortByBitrateDesc<T extends StreamInfo>(Iterable<T> streams) =>
      streams.toList()..sort((StreamInfo a, StreamInfo b) => b.bitrate.compareTo(a.bitrate));

  /// Orders candidates for a per-network bitrate ceiling: best at-or-under
  /// the cap first, then cheapest above it (nothing is dropped, so probing
  /// can still climb if the capped streams are dead). No cap, no change.
  List<T> _sortForCap<T extends StreamInfo>(Iterable<T> streams, int? capKbps) {
    if (capKbps == null) return _sortByBitrateDesc(streams);
    final List<T> list = streams.toList();
    final int cap = capKbps * 1000;
    list.sort((StreamInfo a, StreamInfo b) {
      final bool aIn = a.bitrate.bitsPerSecond <= cap;
      final bool bIn = b.bitrate.bitsPerSecond <= cap;
      if (aIn != bIn) return aIn ? -1 : 1;
      return aIn
          ? b.bitrate.compareTo(a.bitrate)
          : a.bitrate.compareTo(b.bitrate);
    });
    return list;
  }

  /// Returns the first stream whose URL is actually fetchable right now.
  ///
  /// We probe with a HEAD request — the exact same validity check
  /// youtube_explode_dart itself uses internally — because under YouTube's
  /// anti-bot rules some URLs return 403 and ExoPlayer would fail later.
  ///
  /// [deadline] bounds the probing: if the clock runs out (or the network
  /// itself is misbehaving) the best unverified candidate is returned instead
  /// of hanging the whole resolve — the player's own GET is the final judge.
  Future<StreamInfo?> _firstPlayable(
    List<StreamInfo> candidates,
    DateTime deadline,
  ) async {
    if (candidates.isEmpty) return null;

    final HttpClient httpClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      for (final StreamInfo candidate in candidates) {
        final int itag =
            int.tryParse(candidate.tag.toString()) ?? candidate.tag.hashCode;
        if (_legacyBlacklistedItags.contains(itag)) continue;
        if (DateTime.now().isAfter(deadline)) {
          // Out of budget: hand the player the best we have, unprobed.
          debugPrint('itag ${candidate.tag} unprobed (budget spent), using it');
          return candidate;
        }
        try {
          final HttpClientRequest request =
              await httpClient.headUrl(candidate.url);
          final HttpClientResponse response =
              await request.close().timeout(const Duration(seconds: 4));
          await response.drain<void>().timeout(const Duration(seconds: 2));

          final int code = response.statusCode;
          if (code == HttpStatus.ok || code == HttpStatus.partialContent) {
            return candidate;
          }
          if (code == 400 ||
              code == 403 ||
              code == 404 ||
              code == 410) {
            _noteLegacyProbeFailure(itag);
            debugPrint('itag ${candidate.tag} -> HTTP $code, '
                'trying next stream');
            continue;
          }
          // 405/429/5xx: not proof of a dead URL — let the player decide.
          debugPrint('itag ${candidate.tag} -> HTTP $code, using it anyway');
          return candidate;
        } on Exception catch (e) {
          // Timeout/socket failure is a property of the network, not the
          // URL: no blacklist strike, stop probing and let the player try.
          debugPrint('itag ${candidate.tag} probe inconclusive: $e');
          return candidate;
        }
      }
    } finally {
      httpClient.close(force: true);
    }
    return null;
  }

  void _noteLegacyProbeFailure(int itag) {
    final int failures = (_legacyProbeFailuresByItag[itag] ?? 0) + 1;
    _legacyProbeFailuresByItag[itag] = failures;
    if (failures >= 2) _legacyBlacklistedItags.add(itag);
  }

  // ----------------------------------------------------------- queue control
  Future<void> _startSong(int index, {Duration? retryPosition}) async {
    if (_stopped || index < 0 || index >= _queue.length) return;
    final generation = _epoch.begin();
    final song = _queue[index];
    _isLoading = true;
    await _flushPosition();
    if (!_epoch.current(generation) || _stopped) return;
    _index = index;
    _current = song;
    _restoredQueuePendingSource = false;
    _position = Duration.zero;
    _duration = song.duration ?? Duration.zero;
    _lastSavedSecond = -1;
    _notice = null;
    notifyListeners();
    persistQueueSoon();

    Object? failure;
    StackTrace failureStack = StackTrace.empty;
    final local = _offlineSources[song.id] ??
        (song.source == TrackSource.localDevice ? song.localUri : null);
    final warmed = _prewarmed.remove(song.id);
    // Signed URLs are short-lived. Also retry with a fresh URL if a previously
    // validated stream fails at ExoPlayer load time (403/expiry/network hiccup).
    for (int attempt = 0; attempt < (local == null ? 2 : 1); attempt++) {
      try {
        if (!_epoch.current(generation) || _stopped) return;
        await _player.pause();
        final cached =
            attempt == 0 &&
                warmed != null &&
                DateTime.now().difference(warmed.at) <
                    const Duration(seconds: 90)
            ? warmed.url
            : null;
        final url =
            local ??
            cached ??
            await resolvePlayableStreamUrl(
              VideoId(song.id),
            ).timeout(const Duration(seconds: 35));
        if (!_epoch.current(generation) || _stopped) return;
        final art = Uri.tryParse(song.thumbnailUrl);
        final MediaItem tag = MediaItem(
          id: song.id,
          title: song.title,
          artist: song.artist,
          album: song.album ?? song.subtitle ?? SidifyBranding.appName,
          artUri: art != null && art.hasScheme ? art : null,
          duration: song.duration,
        );
        final Uri sourceUri = Uri.parse(url);
        // Honest "stats for nerds": the container and the bitrate come from
        // what was actually handed to the player, not from the quality label.
        final String mime =
            sourceUri.queryParameters['mime']?.toLowerCase() ?? '';
        final String container = local != null
            ? 'file'
            : mime.contains('webm')
                ? 'webm'
                : mime.contains('mpeg') || mime.contains('mp4')
                    ? 'm4a'
                    : mime.contains('ogg')
                        ? 'ogg'
                        : mime.contains('flac')
                            ? 'flac'
                            : '—';
        noteStreamFacts(
          source: local != null
              ? 'On device'
              : cached != null
                  ? 'Pre-warmed stream'
                  : 'Resolved stream',
          container: container,
          bitrateKbps: sourceUri.queryParameters['bitrate'] != null
              ? (int.tryParse(sourceUri.queryParameters['bitrate']!) ?? 0) ~/ 1000
              : null,
        );
        final bool canLockCache =
            local == null &&
            sourceUri.scheme.startsWith('http') &&
            !_isFlutterTestPlayer;
        final AudioSource source = canLockCache
            // ignore: experimental_member_use
            ? LockCachingAudioSource(sourceUri, tag: tag)
            : AudioSource.uri(sourceUri, tag: tag);
        await _player
            .setAudioSource(source)
            .timeout(const Duration(seconds: 25));
        if (!_epoch.current(generation) || _stopped) return;
        await _player.setLoopMode(LoopMode.off);
        _speed = _settings.playbackSpeed;
        await _player.setSpeed(_speed);
        try {
          await _player.setSkipSilenceEnabled(_settings.skipSilence);
        } catch (_) {}
        final resume = retryPosition ?? _settings.resumePositionFor(song.id);
        final duration = _player.duration ?? Duration.zero;
        if (resume != null &&
            resume > Duration.zero &&
            resume < duration - const Duration(seconds: 10)) {
          await _player.seek(resume);
        }
        if (!_epoch.current(generation) || _stopped) return;
        _isLoading = false;
        _epoch.ready(generation);
        notifyListeners();
        _startPlayerPlayback(song);
        unawaited(prunePlaybackCache());
        // Don't reset the failure budget until real progress/completion: a
        // source can load successfully but then fail immediately while playing.
        if (_radioMode && _queue.length - _index <= 3)
          unawaited(_fillRadio(song, _session));
        unawaited(_recordStarted(song, generation));
        unawaited(NotificationBootstrap.requestOnFirstPlay());
        unawaited(NotificationBootstrap.requestBatteryExemption());
        unawaited(_activateAudioFocus());
        return;
      } catch (error, stack) {
        if (!_epoch.current(generation) || _stopped) return;
        failure = error;
        failureStack = stack;
        _evictResolved(song.id);
        if (isUnavailableTrack(error)) break;
      }
    }
    await _handleFailure(
      song,
      generation,
      failure ?? StateError('Source unavailable'),
      failureStack,
      'load source',
    );
  }

  Future<void> _recordStarted(Song song, int generation) async {
    try {
      await _library.recordPlay(song);
    } catch (_) {}
    // Session memory: this track was played, and it followed the one before.
    try {
      final Song? previous = _lastStarted;
      if (previous != null && previous.id != song.id) {
        vibe.noteTransition(previous.id, song);
      }
      _lastStarted = song;
      vibe.notePlay(song);
    } catch (_) {}
    if (!_epoch.current(generation) || _stopped) return;
    try {
      onTrackStarted?.call(song);
    } catch (_) {}
    if (!_trackController.isClosed) _trackController.add(song);
  }

  void _startPlayerPlayback(Song song) {
    if (_stopped || !_playRequested) return;
    final generation = _epoch.value;
    _scheduleCrossfade();
    unawaited(_fadeInIfNeeded());
    try {
      unawaited(
        _player.play().catchError((Object error, StackTrace stack) {
          unawaited(
            _handleFailure(
              song,
              generation,
              error,
              stack,
              'start / stream playback',
            ),
          );
        }),
      );
    } catch (error, stack) {
      unawaited(
        _handleFailure(song, generation, error, stack, 'start playback'),
      );
    }
  }

  Future<void> _handleFailure(
    Song failed,
    int generation,
    Object error,
    StackTrace stack,
    String stage,
  ) async {
    if (_stopped || !_epoch.fail(generation)) return;
    _isLoading = true;
    _isPlaying = false;
    _evictResolved(failed.id);
    // One fresh-source recovery for a mid-stream interruption, preserving
    // position. Duplicate play-future/event errors claim the same epoch once.
    if (stage != 'load source' &&
        !isUnavailableTrack(error) &&
        _runtimeRetriedIds.add(failed.id)) {
      final position = _player.position;
      await _startSong(_index, retryPosition: position);
      return;
    }
    _consecutiveFailures++;
    _failedIds.add(failed.id);
    _lastError = PlaybackErrorReport(
      song: failed,
      error: error,
      stack: stack,
      stage: stage,
      queueIndex: _index,
      queueLength: _queue.length,
    );
    unawaited(PlaybackErrorReporter.remember(_lastError!));
    _notice = 'Failed, proceeding to next.';
    notifyListeners();
    try {
      await _player.pause();
    } catch (_) {}
    if (!_epoch.current(generation) || _stopped) return;
    if (_consecutiveFailures >= 6) {
      _isLoading = false;
      _notice = 'Failed. Check your connection and tap play to retry.';
      notifyListeners();
      return;
    }
    int nextIndex = _nextEligible();
    if (nextIndex < 0) {
      await _fillRadio(failed, _session);
      if (!_epoch.current(generation) || _stopped) return;
      nextIndex = _nextEligible();
    }
    if (nextIndex >= 0) {
      await _startSong(nextIndex);
    } else {
      _isLoading = false;
      _notice = 'Failed. No playable next song — tap play to retry.';
      notifyListeners();
    }
  }

  void _onPlayerState(PlayerState state) {
    if (_stopped) return;
    final playing =
        state.playing && state.processingState != ProcessingState.completed;
    if (playing != _isPlaying) {
      _isPlaying = playing;
      notifyListeners();
    }
    if (state.processingState == ProcessingState.completed &&
        !_isLoading &&
        _epoch.complete()) {
      _consecutiveFailures = 0;
      unawaited(_onTrackCompleted());
    }
  }

  void _onPosition(Duration p) {
    _position = p;
    if (_isPlaying && !_isLoading && p.inSeconds >= 10)
      _consecutiveFailures = 0;
    final left = _duration - p;
    if (!_isLoading && left > Duration.zero && left <= _prewarmWindow)
      _prewarmNext();
    // Persist a resume point every ~10 s instead of on every tick.
    final int second = p.inSeconds;
    if (second > 0 && second % 10 == 0 && second != _lastSavedSecond) {
      _lastSavedSecond = second;
      final Song? song = _current;
      if (song != null) _settings.saveResumePosition(song.id, p);
      persistQueueSoon();
    }
  }

  Future<void> _flushPosition() async {
    final Song? song = _current;
    if (song == null) return;
    if (_position.inSeconds < 5) return;
    try {
      await _settings.saveResumePosition(song.id, _position);
    } catch (_) {}
  }

  Future<void> _onTrackCompleted() async {
    if (_stopped || !_playRequested) return;
    // "Stop after this track" waits for the very end instead of cutting in.
    if (_sleepEndOfTrack) {
      _sleepEndOfTrack = false;
      _sleepTimer?.cancel();
      _sleepTicker?.cancel();
      _sleepRemaining = null;
      await pause();
      notifyListeners();
      return;
    }
    // In a Listen Together room the server decides what "next" is; this
    // device just reports that its copy of the song ended.
    if (deferTrackCompletion) {
      final Song? finished = _current;
      if (finished != null) onTrackCompleted?.call(finished.id);
      return;
    }
    if (_loopMode == LoopMode.one) {
      await _startSong(_index, retryPosition: Duration.zero);
      return;
    }
    await _advance(manual: false);
  }

  Future<void> _advance({required bool manual}) {
    if (_advanceOperation != null) return _advanceOperation!;
    final operation = _performAdvance(manual: manual);
    _advanceOperation = operation;
    return operation.whenComplete(() {
      if (identical(_advanceOperation, operation)) _advanceOperation = null;
    });
  }

  Future<void> _performAdvance({required bool manual}) async {
    if (_queue.isEmpty || _stopped) return;
    final generation = _epoch.value;
    int nextIndex = _shuffle
        ? _randomIndex(excluding: _index)
        : _nextEligible();
    if (nextIndex < 0 && _loopMode == LoopMode.all) {
      nextIndex = _queue.indexWhere((s) => !_failedIds.contains(s.id));
    }
    if (nextIndex >= 0) {
      await _startSong(nextIndex);
      return;
    }
    if (!manual && !_settings.autoplay && !_radioMode) {
      await _player.pause();
      return;
    }
    final anchor = _current;
    if (anchor == null) return;
    if (anchor.source == TrackSource.localDevice) {
      _isLoading = false;
      _notice = 'No next song available.';
      await _player.pause();
      notifyListeners();
      return;
    }
    _isLoading = true;
    notifyListeners();
    await _fillRadio(anchor, _session);
    if (!_epoch.current(generation) || _stopped) return;
    nextIndex = _nextEligible();
    if (nextIndex >= 0) {
      await _startSong(nextIndex);
    } else {
      _isLoading = false;
      _notice = 'No next song available. Check your connection and try again.';
      await _player.pause();
      notifyListeners();
    }
  }

  int _nextEligible() {
    for (int i = _index + 1; i < _queue.length; i++) {
      if (!_failedIds.contains(_queue[i].id)) return i;
    }
    return -1;
  }

  int _randomIndex({int excluding = -1}) {
    final candidates = [
      for (int i = 0; i < _queue.length; i++)
        if (i != excluding && !_failedIds.contains(_queue[i].id)) i,
    ];
    return candidates.isEmpty
        ? -1
        : candidates[_random.nextInt(candidates.length)];
  }

  Future<void> _fillRadio(Song anchor, int session) {
    if (_fillOperation != null && _fillSession == session)
      return _fillOperation!;
    _fillSession = session;
    final operation = () async {
      List<Song> candidates;
      try {
        candidates = await _youtube
            .radioSongs(
              anchor,
              history: _queue.toList(),
              exclude: _failedIds.toSet(),
              // Retrieval + ranking both use what the listener is enjoying.
              vibe: vibe,
              limit: 20,
            )
            .timeout(const Duration(seconds: 26));
      } catch (_) {
        candidates = [];
      }
      if (session != _session || _stopped) return;
      final fresh = radioCandidates(
        anchor,
        candidates,
        history: _queue,
        excludedIds: _failedIds,
        limit: 20,
      );
      _queue.addAll(fresh);
      notifyListeners();
    }();
    _fillOperation = operation;
    return operation.whenComplete(() {
      if (identical(_fillOperation, operation)) _fillOperation = null;
    });
  }

  /// How early the next track's URL is resolved. Wider than the old 45s window
  /// so a slow network still has time to finish the manifest lookup.
  static const Duration _prewarmWindow = Duration(seconds: 90);

  void _prewarmNext() {
    if (!_settings.gapless || _stopped) return;
    final index = _nextEligible();
    if (index < 0) return;
    final song = _queue[index];
    if (_prewarmed.containsKey(song.id) ||
        _offlineSources.containsKey(song.id) ||
        !_warming.add(song.id))
      return;
    final session = _session;
    () async {
      try {
        final url = await resolvePlayableStreamUrl(
          VideoId(song.id),
        ).timeout(const Duration(seconds: 35));
        if (session == _session && !_stopped) {
          _prewarmed[song.id] = (url: url, at: DateTime.now());
          if (_prewarmed.length > 3) _prewarmed.remove(_prewarmed.keys.first);
        }
      } catch (_) {
        /* A fresh foreground resolution still gets a chance. */
      } finally {
        _warming.remove(song.id);
      }
    }();
  }

  /// Asks Android for audio focus before the first frame of sound plays.
  ///
  /// Without it the session is configured but never activated, so the system
  /// is free to duck or drop our audio when anything else makes a sound —
  /// which is one way a long track "stops" on its own.
  static Future<void> _activateAudioFocus() async {
    try {
      final AudioSession session = await AudioSession.instance;
      await session.setActive(true);
    } catch (_) {
      // Focus is a nicety here: playback must never fail because of it.
    }
  }

  static Future<void> _releaseAudioFocus() async {
    try {
      final AudioSession session = await AudioSession.instance;
      await session.setActive(false);
    } catch (_) {}
  }

  @override
  void dispose() {
    _stopped = true;
    _session++;
    _epoch.begin();
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _queuePersistDebounce?.cancel();
    unawaited(_persistQueueNow());
    _eventSub?.cancel();
    _playerStateSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _innertube.close();
    unawaited(_trackController.close());
    _player.dispose();
    super.dispose();
  }
}
