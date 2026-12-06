import 'package:flutter/material.dart';

import '../../core/models/album_card.dart';
import '../../core/models/playlist.dart';
import '../../core/models/song.dart';
import '../../services/yt_music_parser.dart';
import '../album/album_page.dart';
import '../library/playlist_detail_page.dart';
import '../player/full_player_page.dart';

/// Route names + the app's page openers. Pushed pages keep the mini player
/// docked underneath (the shell's dock layer handles that); the full player
/// is the one route that covers it.
abstract final class SidifyRoutes {
  static const String fullPlayer = 'sidify/full-player';
  static const String musicVideoFullscreen =
      'sidify/music-video-fullscreen';
  static const String album = 'sidify/album';
  static const String artist = 'sidify/artist';
  static const String playlist = 'sidify/playlist';
  static const String browse = 'sidify/browse';
  static const String together = 'sidify/together';
  static const String settings = 'sidify/settings';
  static const String movies = 'sidify/movies';
}

/// The one route for the full player: a sheet *over* the app rather than a
/// page in front of it.
///
/// It has to be non-opaque. BitChord's player is dragged down onto the app —
/// what the finger reveals on the way down is the homepage it was opened
/// from, not black — and a route that paints the shell out behind it can
/// only ever reveal nothing. The slide is the player's own (`_dismiss`), so
/// the route itself arrives with no transition of its own.
Route<void> fullPlayerRoute() {
  return PageRouteBuilder<void>(
    opaque: false,
    barrierColor: null,
    settings: const RouteSettings(name: SidifyRoutes.fullPlayer),
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) => const FullPlayerPage(),
  );
}

void openFullPlayer(BuildContext context) {
  Navigator.of(context).push(fullPlayerRoute());
}

void openAlbum(BuildContext context, AlbumCard album, {bool musicOnly = false}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => AlbumPage(album: album, musicOnly: musicOnly),
      settings: const RouteSettings(name: SidifyRoutes.album),
    ),
  );
}

void openPlaylist(BuildContext context, Playlist playlist) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PlaylistDetailPage(playlist: playlist),
      settings: const RouteSettings(name: SidifyRoutes.playlist),
    ),
  );
}

void openBrowse(BuildContext context, MusicBrowseItem item) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => AlbumPage.fromBrowse(item: item),
      settings: const RouteSettings(name: SidifyRoutes.browse),
    ),
  );
}

/// A song's album, as an album card (the engine's album = an encoded search).
AlbumCard albumCardForSong(Song song) => AlbumCard(
      query: '${song.album ?? song.title} ${song.artist}',
      title: song.album ?? song.title,
      artist: song.artist,
    );
