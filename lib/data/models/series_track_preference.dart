import 'dart:convert';

class SeriesTrackPreference {
  final String language;
  final String title;
  final int relativeIndex;

  /// Whether the track only carries the foreign dialogue. Null when the choice
  /// was kept before this was recorded.
  final bool? forced;

  /// When the choice was made, in milliseconds, so the latest of several wins.
  /// Zero when it was kept before this was recorded.
  final int at;

  /// The server's id of the series it was made on, empty from the IPTV player.
  final String origin;

  const SeriesTrackPreference({
    required this.language,
    this.title = '',
    this.relativeIndex = 0,
    this.forced,
    this.at = 0,
    this.origin = '',
  });

  static const empty = SeriesTrackPreference(language: '');
  static const none = SeriesTrackPreference(language: 'none');

  bool get isNone => language.toLowerCase() == 'none';

  /// Nothing to match a track on. Plenty of tracks carry no language tag,
  /// forced and SDH ones especially, so a title alone still counts.
  bool get isEmpty => language.isEmpty && title.isEmpty;
  bool get isNotEmpty => !isEmpty;

  Map<String, dynamic> toJson() => {
        'language': language,
        'title': title,
        'relativeIndex': relativeIndex,
        if (forced != null) 'forced': forced,
        if (at > 0) 'at': at,
        if (origin.isNotEmpty) 'origin': origin,
      };

  factory SeriesTrackPreference.fromJson(Map<String, dynamic> json) {
    return SeriesTrackPreference(
      language: json['language'] as String? ?? '',
      title: json['title'] as String? ?? '',
      relativeIndex: json['relativeIndex'] as int? ?? 0,
      forced: json['forced'] as bool?,
      at: json['at'] as int? ?? 0,
      origin: json['origin'] as String? ?? '',
    );
  }

  factory SeriesTrackPreference.fromRawString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return empty;
    if (trimmed == 'none') return none;
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
        return SeriesTrackPreference.fromJson(decoded);
      } catch (_) {}
    }
    return SeriesTrackPreference(language: trimmed);
  }

  SeriesTrackPreference stamped(int at, String origin) => SeriesTrackPreference(
    language: language,
    title: title,
    relativeIndex: relativeIndex,
    forced: forced,
    at: at,
    origin: origin,
  );

  String toRawString() {
    if (isEmpty) return '';
    if (isNone && at == 0) return 'none';
    return jsonEncode(toJson());
  }

  @override
  String toString() =>
      'SeriesTrackPreference(language: $language, title: $title, '
      'relativeIndex: $relativeIndex)';
}
