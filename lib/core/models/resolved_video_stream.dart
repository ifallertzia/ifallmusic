/// One resolved video-only stream for a song's music-video picture: the
/// URL, the rendition it was asked at, and every height the video offers
/// (largest first) for the quality sheet.
class ResolvedVideoStream {
  const ResolvedVideoStream({
    required this.url,
    required this.width,
    required this.height,
    required this.heights,
  });

  final Uri url;
  final int width;
  final int height;

  /// Every height this video offers, largest first.
  final List<int> heights;

  /// Width over height. BitChord rejects anything narrower than 1.2 as a
  /// still cover held in a video's clothing — nothing worth decoding.
  double get aspect => height > 0 ? width / height : 0;

  static const double minVideoAspect = 1.2;
}
