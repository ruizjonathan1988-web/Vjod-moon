import 'dart:async';

import 'package:jellyfin_preference/jellyfin_preference.dart';

class RecentSearchesStore {
  /// One list for the whole device, before each person had their own.
  static const _sharedKey = 'recent_searches_v1';
  static const _maxEntries = 12;

  final PreferenceStore _store;

  /// Who is using the app now, null when nobody is signed in.
  final String? Function() _userId;

  /// Whether the profile in use is a child's.
  final bool Function()? _kidsMode;

  RecentSearchesStore(
    this._store,
    this._userId, {
    bool Function()? kidsMode,
  }) : _kidsMode = kidsMode;

  String get _storageKey {
    final user = _userId() ?? '';
    return user.isEmpty ? _sharedKey : '${_sharedKey}_$user';
  }

  /// The shared list goes to the first person who opens the search, once. A
  /// child's profile never takes it: it may hold what the grown-ups looked for.
  List<String> _read() {
    final key = _storageKey;
    final own = _store.getStringList(key);
    if (key == _sharedKey) return own ?? const [];
    final shared = _store.getStringList(_sharedKey);
    if (shared == null || (_kidsMode?.call() ?? false)) return own ?? const [];
    unawaited(_store.remove(_sharedKey));
    // Its own come first: a search made in kids mode may already be there.
    final merged = [...?own, ...shared];
    unawaited(_store.setStringList(key, merged));
    return merged;
  }

  List<String> get recent {
    final values = _read();
    final normalized = <String>[];
    final seen = <String>{};

    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) continue;
      final key = trimmed.toLowerCase();
      if (seen.add(key)) {
        normalized.add(trimmed);
      }
      if (normalized.length >= _maxEntries) {
        break;
      }
    }

    return normalized;
  }

  Future<void> add(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final current = recent;
    final next = <String>[trimmed];
    final seen = <String>{trimmed.toLowerCase()};

    for (final value in current) {
      final key = value.toLowerCase();
      if (seen.add(key)) {
        next.add(value);
      }
      if (next.length >= _maxEntries) {
        break;
      }
    }

    await _store.setStringList(_storageKey, next);
  }

  Future<void> clear() async {
    await _store.remove(_storageKey);
  }
}
