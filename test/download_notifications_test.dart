/// The download card: what the notification shade is told while a song
/// is coming down, and what it says when it lands.
///
/// Posting itself belongs to Android and is exercised on a device; what is
/// pinned here is the mapping from a download to a card, because that is the
/// part with the numbers in it — a percentage that never moves, or a card that
/// announces last week's downloads again at every launch, is a bug nobody can
/// see without a phone in front of them.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ifallmusic/core/models/song.dart';
import 'package:ifallmusic/core/services/download_notifications.dart';
import 'package:ifallmusic/core/services/music_download_service.dart';

MusicDownloadJob _song({
  String id = 's1',
  MusicDownloadPhase phase = MusicDownloadPhase.running,
  double fraction = 0.42,
  int received = 4200000,
  int size = 10000000,
}) {
  final MusicDownloadJob job = MusicDownloadJob(
    song: Song(
      id: id,
      title: 'Glass Track',
      artist: 'Glass Artist',
      thumbnailUrl: '',
    ),
  )
    ..phase = phase
    ..fraction = fraction
    ..received = received
    ..size = size;
  return job;
}

void main() {
  group('song download card', () {
    test('a running song carries a live percentage', () {
      final DownloadNotice notice = musicDownloadNotice(_song());
      expect(notice.state, DownloadNoticeState.running);
      expect(notice.percent, 42);
      expect(notice.body, startsWith('42%'));
      expect(notice.title, 'Glass Track · Glass Artist');
    });

    test('bytes read as received-of-total', () {
      final DownloadNotice notice = musicDownloadNotice(_song());
      expect(notice.body, contains('of'));
      expect(notice.isLive, isTrue);
    });

    test('finished says Downloaded', () {
      final DownloadNotice notice = musicDownloadNotice(
        _song(phase: MusicDownloadPhase.done, fraction: 1),
      );
      expect(notice.state, DownloadNoticeState.done);
      expect(notice.body, 'Downloaded · ${notice.detail}');
      expect(notice.body, startsWith('Downloaded'));
    });

    test('cancelled says nothing at all', () {
      expect(
        musicDownloadNotice(_song(phase: MusicDownloadPhase.cancelled)).body,
        '',
      );
    });
  });

  group('card identity', () {
    test('the same download always redraws the same card', () {
      expect(musicDownloadNotice(_song()).id, musicDownloadNotice(_song()).id);
      expect(
        musicDownloadNotice(_song(id: 's1')).id,
        isNot(musicDownloadNotice(_song(id: 's2')).id),
      );
    });

    test('card ids stay in their own band, away from the update reminder', () {
      for (final String key in <String>['song:a', 'song:b', 'song:zzzz']) {
        final int id = downloadNotificationId(key);
        expect(id, greaterThanOrEqualTo(8200));
        expect(id, lessThan(8200 + 900000));
        expect(id, isNot(7401));
      }
    });

    test('the payload carries the download key back on a tap', () {
      final DownloadNotice notice = musicDownloadNotice(_song());
      expect(notice.payload, '${DownloadNotifications.payloadPrefix}song:s1');
    });
  });

  group('every state has a line', () {
    test('no download state is left without a body', () {
      for (final DownloadNoticeState state in DownloadNoticeState.values) {
        final DownloadNotice notice = DownloadNotice(
          key: 'k',
          title: 'Title',
          state: state,
          percent: 7,
        );
        expect(
          notice.body,
          state == DownloadNoticeState.canceled ? '' : isNotEmpty,
          reason: '$state needs a body',
        );
      }
    });
  });
}
