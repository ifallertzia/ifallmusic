/// The music-video picture on songs: which rows carry one, how heights
/// are named, and the held-quality setting — the pure logic around
/// `MusicVideoEngine`, without a device or a stream.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'package:ifallmusic/core/models/resolved_video_stream.dart';
import 'package:ifallmusic/core/models/song.dart';
import 'package:ifallmusic/core/services/music_video_engine.dart';
import 'package:ifallmusic/core/services/settings_service.dart';
import 'package:ifallmusic/ui/player/music_video_surface.dart';

Song _song({
  String? musicVideoType,
  String thumbnailUrl = '',
  TrackSource source = TrackSource.ytMusic,
}) =>
    Song(
      id: 'videoid1234',
      title: 'Song',
      artist: 'Artist',
      thumbnailUrl: thumbnailUrl,
      musicVideoType: musicVideoType,
      source: source,
    );

void main() {
  group('hasVideoPicture', () {
    test('an ATV audio track is a still cover, not a picture', () {
      expect(
        _song(musicVideoType: 'MUSIC_VIDEO_TYPE_ATV').hasVideoPicture,
        isFalse,
      );
    });

    test('OMV and official-source rows are videos', () {
      expect(
        _song(musicVideoType: 'MUSIC_VIDEO_TYPE_OMV').hasVideoPicture,
        isTrue,
      );
      expect(
        _song(musicVideoType: 'MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC')
            .hasVideoPicture,
        isTrue,
      );
    });

    test('podcast episodes never show a picture', () {
      expect(
        _song(musicVideoType: 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE')
            .hasVideoPicture,
        isFalse,
      );
    });

    test('untyped rows fall back to the 16:9 poster thumbnail', () {
      expect(
        _song(thumbnailUrl: 'https://i.ytimg.com/vi/abc/hqdefault.jpg')
            .hasVideoPicture,
        isTrue,
      );
      expect(
        _song(
          thumbnailUrl:
              'https://lh3.googleusercontent.com/photo=w544-h544',
        ).hasVideoPicture,
        isFalse,
      );
    });

    test('on-device files never resolve a stream', () {
      expect(
        _song(
          musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
          source: TrackSource.localDevice,
        ).hasVideoPicture,
        isFalse,
      );
    });
  });

  group('videoQualityLabel', () {
    test('marketing names at the top of the ladder, heights below', () {
      expect(videoQualityLabel(4320), '8K');
      expect(videoQualityLabel(2160), '4K');
      expect(videoQualityLabel(1440), '2K');
      expect(videoQualityLabel(1080), 'FullHD');
      expect(videoQualityLabel(720), 'HD');
      expect(videoQualityLabel(480), '480p');
      expect(videoQualityLabel(360), '360p');
    });
  });

  group('ResolvedVideoStream', () {
    test('aspect is width over height; a still cover is rejected', () {
      final ResolvedVideoStream video = ResolvedVideoStream(
        url: Uri.parse('https://example.invalid/v'),
        width: 1280,
        height: 720,
        heights: <int>[720, 480],
      );
      expect(video.aspect, closeTo(16 / 9, 0.01));
      expect(
        video.aspect >= ResolvedVideoStream.minVideoAspect,
        isTrue,
      );

      final ResolvedVideoStream cover = ResolvedVideoStream(
        url: Uri.parse('https://example.invalid/c'),
        width: 720,
        height: 720,
        heights: <int>[720],
      );
      expect(cover.aspect, 1);
      expect(
        cover.aspect >= ResolvedVideoStream.minVideoAspect,
        isFalse,
      );
    });
  });

  group('music video settings', () {
    test('quality is Auto (null) until held, and clearing restores Auto',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsService settings = SettingsService(prefs);

      expect(settings.musicVideoQuality, isNull);
      expect(settings.musicVideosEnabled, isTrue);

      await settings.setMusicVideoQuality(720);
      expect(settings.musicVideoQuality, 720);

      await settings.setMusicVideoQuality(null);
      expect(settings.musicVideoQuality, isNull);

      await settings.setMusicVideosEnabled(false);
      expect(settings.musicVideosEnabled, isFalse);
    });
  });

  testWidgets('a surface with no engine attached draws nothing, safely',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 320,
          height: 180,
          child: MusicVideoSurface(videoId: 'videoid1234', fit: true),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(VideoPlayer), findsNothing);
    expect(tester.takeException(), isNull);

    // Releasing the surface starts the engine's 4s release grace; let it
    // fire so no timer is left pending at teardown.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  });
}
