import 'dart:async';

import 'package:flutter/foundation.dart';

import '../vjod/xtream_catalog.dart';
import 'tonight_engine.dart';

/// Finds which of Tonight's films the IPTV has: those need no request, they
/// start at once.
abstract final class TonightIptv {
  /// A film the server lacks, known by its TMDB id: what the IPTV can bring.
  static bool wants(TonightCandidate c) =>
      c.isMovie &&
      c.tmdbId != null &&
      (c.availability == TonightAvailability.requestable ||
          c.availability == TonightAvailability.requested);

  /// The copy to play out of [copies]: one in the profile's [languages], or
  /// one that may hold them. A film only there in another language is left
  /// out, since nobody could follow it.
  static XtreamTitle? copyToPlay(
    List<XtreamTitle> copies,
    List<String> languages,
  ) {
    for (final copy in orderByLanguages(copies, languages)) {
      if (languages.isEmpty ||
          copy.tag.isEmpty ||
          isPreferredLanguage(copy.tag, languages) ||
          languageName(copy.tag) == 'Multilingue') {
        return copy;
      }
    }
    return null;
  }

  /// [candidates], the films the IPTV has marked as such.
  ///
  /// [copiesOf] answers from memory and, for a film never looked up, asks
  /// for it; [loaded] then says that answers came. With [wait], they are
  /// waited for up to [patience]: a slow seedbox costs the evening its IPTV
  /// films, never the evening.
  static Future<List<TonightCandidate>> mark(
    List<TonightCandidate> candidates, {
    required List<XtreamTitle> Function(String tmdbId) copiesOf,
    required Listenable loaded,
    required List<String> languages,
    bool wait = true,
    Duration patience = const Duration(seconds: 6),
  }) async {
    final ids = {
      for (final c in candidates)
        if (wants(c)) '${c.tmdbId}',
    };
    if (ids.isEmpty) return candidates;

    // Every film is asked for, so that they leave in one request.
    bool lookUp() => ids.where((id) => copiesOf(id).isNotEmpty).isNotEmpty;
    if (!lookUp() && wait) {
      final answered = Completer<void>();
      void check() {
        if (!answered.isCompleted && lookUp()) answered.complete();
      }

      loaded.addListener(check);
      try {
        await answered.future.timeout(patience, onTimeout: () {});
      } finally {
        loaded.removeListener(check);
      }
    }
    return [
      for (final c in candidates)
        if (wants(c))
          switch (copyToPlay(copiesOf('${c.tmdbId}'), languages)) {
            final copy? => c.copyWith(
              availability: TonightAvailability.iptv,
              iptv: copy,
            ),
            null => c,
          }
        else
          c,
    ];
  }
}
