import 'language_codes.dart';

bool languageMatchesPreferred(
  String? streamLanguage,
  String preferredNormalized,
  String preferredIso3,
) {
  final stream = normalizeLanguage(streamLanguage);
  if (stream.isEmpty || preferredNormalized.isEmpty) {
    return false;
  }
  if (stream == preferredNormalized) {
    return true;
  }

  final stream3 = toIso3Language(stream);
  return stream3.isNotEmpty &&
      (_iso3Aliases[stream3] ?? stream3) ==
          (_iso3Aliases[preferredIso3] ?? preferredIso3);
}

/// The languages with two three-letter codes. The server says `fre` where a
/// player may say `fra`.
const _iso3Aliases = {
  'alb': 'sqi', 'arm': 'hye', 'baq': 'eus', 'bur': 'mya', 'chi': 'zho',
  'cze': 'ces', 'dut': 'nld', 'fre': 'fra', 'geo': 'kat', 'ger': 'deu',
  'gre': 'ell', 'ice': 'isl', 'mac': 'mkd', 'mao': 'mri', 'may': 'msa',
  'per': 'fas', 'rum': 'ron', 'slo': 'slk', 'tib': 'bod', 'wel': 'cym',
};

String normalizeLanguage(String? language) {
  if (language == null) {
    return '';
  }
  final normalized = language.trim().toLowerCase();
  if (normalized.isEmpty) {
    return '';
  }
  return normalized.split(RegExp(r'[-_]')).first;
}

String toIso3Language(String language) {
  if (language.length == 3) {
    return language;
  }
  return kIso6391To6392[language] ?? language;
}
