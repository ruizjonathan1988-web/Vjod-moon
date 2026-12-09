import 'tv_sources.dart';

/// The sources a channel stuttered on, and for how long they rest.
///
/// A match night chokes every shared account in turn: a source that stuttered
/// at 21:10 may hold again at 21:40. A source therefore rests [keep] (10 min),
/// then may be tried again; and when they all rest, the one that stuttered
/// longest ago is tried rather than giving up with « aucune autre source ».
class StallMemory {
  StallMemory({this.keep = const Duration(minutes: 10)});

  final Duration keep;
  final Map<String, DateTime> _at = {};

  void remember(String channelId, String sourceKey, DateTime now) => _at['$channelId|$sourceKey'] = now;

  bool resting(String channelId, String sourceKey, DateTime now) {
    final t = _at['$channelId|$sourceKey'];
    return t != null && now.difference(t) < keep;
  }

  /// Where to go after a stutter, in the relay's own order. Empty only when no
  /// other source can be opened at all (failed, duplicate, account full).
  /// [retry] tells the caller every source was resting and the oldest is retried.
  ({List<TvSource> sources, bool retry}) candidates(
      String channelId, List<TvSource> all, String? currentKey, DateTime now) {
    final usable = all
        .where((x) => x.key != currentKey && x.ok != false && !x.duplicate && !x.takenElsewhere)
        .toList();
    final fresh = usable.where((x) => !resting(channelId, x.key, now)).toList();
    if (fresh.isNotEmpty || usable.isEmpty) return (sources: fresh, retry: false);
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    usable.sort((a, b) =>
        (_at['$channelId|${a.key}'] ?? epoch).compareTo(_at['$channelId|${b.key}'] ?? epoch));
    return (sources: [usable.first], retry: true);
  }
}
