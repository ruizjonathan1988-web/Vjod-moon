import '../../util/vjod_genres.dart';

class MediaBarSlideItem {
  final String itemId;
  final String serverId;
  final String title;
  final String? overview;
  final String? backdropUrl;

  /// The wide banner art, which usually has the title painted into it.
  final String? bannerUrl;
  final String? logoUrl;
  final String? posterUrl;
  final String? officialRating;
  final int? year;
  final List<String> genres;

  /// Les genres à afficher : en français, sans doublon.
  List<String> get displayGenres => vjodGenres(genres);
  final Duration? runtime;

  /// « 1 h 47 », ou null pour une série, dont la durée ne dit rien.
  String? get lengthLabel {
    final d = runtime;
    if (d == null || d.inMinutes <= 0 || itemType == 'Series') return null;
    final m = d.inMinutes.remainder(60);
    return d.inHours == 0
        ? '$m min'
        : '${d.inHours} h ${m.toString().padLeft(2, '0')}';
  }

  final double? communityRating;
  final int? criticRating;
  final String? tmdbId;
  final String? imdbId;
  final String itemType;
  final List<Map<String, dynamic>> remoteTrailers;

  /// Why the slide is there, shown above its details, such as the evening
  /// it was picked for.
  final String? kicker;

  /// What the slide is to Tonight: [roleResume], [rolePick] or
  /// [roleRequest]. Null outside Tonight.
  final String? role;

  /// The line a Tonight card shows under itself, when it isn't worked out
  /// on screen, such as how much of an episode is left.
  final String? caption;

  /// How far the viewer got, for what is there to resume.
  final double? progress;

  static const roleResume = 'resume';
  static const rolePick = 'pick';
  static const roleRequest = 'request';

  const MediaBarSlideItem({
    required this.itemId,
    required this.serverId,
    required this.title,
    this.overview,
    this.backdropUrl,
    this.bannerUrl,
    this.logoUrl,
    this.posterUrl,
    this.officialRating,
    this.year,
    this.genres = const [],
    this.runtime,
    this.communityRating,
    this.criticRating,
    this.tmdbId,
    this.imdbId,
    this.itemType = 'Movie',
    this.remoteTrailers = const [],
    this.kicker,
    this.role,
    this.caption,
    this.progress,
  });

  MediaBarSlideItem withKicker(String? kicker) => withTonight(
    kicker: kicker,
    role: role,
    caption: caption,
    progress: progress,
  );

  MediaBarSlideItem withTonight({
    String? kicker,
    String? role,
    String? caption,
    double? progress,
  }) => MediaBarSlideItem(
    itemId: itemId,
    serverId: serverId,
    title: title,
    overview: overview,
    backdropUrl: backdropUrl,
    bannerUrl: bannerUrl,
    logoUrl: logoUrl,
    posterUrl: posterUrl,
    officialRating: officialRating,
    year: year,
    genres: genres,
    runtime: runtime,
    communityRating: communityRating,
    criticRating: criticRating,
    tmdbId: tmdbId,
    imdbId: imdbId,
    itemType: itemType,
    remoteTrailers: remoteTrailers,
    kicker: kicker,
    role: role,
    caption: caption,
    progress: progress,
  );
}
