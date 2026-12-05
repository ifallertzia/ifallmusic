/// Where movies and TV shows live now.
///
/// The Movies & Series section left this app in 2.13. Rather than pretend it
/// is coming back, the movie button on Home says plainly that it moved, shows
/// what the other app looks like, and downloads it.
class SidStream {
  const SidStream._();

  static const String appName = 'SidStream';

  static const String repoUrl = 'https://github.com/siddharthmp4/Sidstream-';

  /// The always-latest APK. The `sidstream-latest` release is moved on every
  /// build of that app, so this one link never goes stale.
  static const String apkUrl =
      'https://github.com/siddharthmp4/Sidstream-/releases/download/sidstream-latest/SidStream.apk';

  /// What the file is called once it is on the phone.
  static const String apkFileName = 'SidStream.apk';

  /// Three screens of SidStream (the ones in its README), bundled so this page
  /// works offline and never depends on a hotlink.
  static const List<String> screenshots = <String>[
    'assets/images/sidstream/01_home.jpg',
    'assets/images/sidstream/02_search.jpg',
    'assets/images/sidstream/03_downloads.jpg',
  ];
}
