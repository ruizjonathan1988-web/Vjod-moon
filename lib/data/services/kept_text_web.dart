import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

const _database = 'vjod_kept';
const _store = 'texts';

/// A browser that never answers (a locked profile, a private window) must not
/// hold Home back.
const _patience = Duration(seconds: 2);

Future<web.IDBDatabase>? _opening;

/// It let [_patience] run out once: Home doesn't wait for it again at every
/// read of this launch.
bool _silent = false;

/// Set in the browser's other storage while a clearing is owed: one that
/// failed is done before anything is read again, even on a later launch.
const _owedKey = 'vjod_kept_to_clear';

Future<web.IDBDatabase> _open() {
  if (_silent) return Future.error(StateError('IndexedDB : sans réponse'));
  final opening = _opening ??= _openOnce();
  // A refusal isn't kept: the next call asks again.
  opening.then<void>((_) {}, onError: (Object _) => _opening = null);
  return opening;
}

Future<web.IDBDatabase> _openOnce() {
  final done = Completer<web.IDBDatabase>();
  var late = false;
  final request = web.window.indexedDB.open(_database, 1);
  request.onupgradeneeded = (web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore(_store);
  }.toJS;
  request.onsuccess = (web.Event _) {
    final db = request.result as web.IDBDatabase;
    // Too late for whoever asked: the next one opens its own.
    if (late) {
      _silent = false;
      db.close();
      return;
    }
    db.onclose = ((web.Event _) => _opening = null).toJS;
    // Another tab asks for the database: this one lets go of it.
    db.onversionchange = (web.Event _) {
      _opening = null;
      db.close();
    }.toJS;
    done.complete(db);
  }.toJS;
  request.onerror = (web.Event _) {
    if (!done.isCompleted) done.completeError(_refusal(request.error));
  }.toJS;
  return done.future.timeout(
    _patience,
    onTimeout: () {
      late = _silent = true;
      throw TimeoutException('IndexedDB : sans réponse', _patience);
    },
  );
}

StateError _refusal(web.DOMException? error) =>
    StateError('IndexedDB : ${error?.name ?? 'refus'}');

/// Runs [ask] in a transaction of its own and gives its result once the
/// browser has committed it.
Future<JSAny?> _run(
  String mode,
  web.IDBRequest Function(web.IDBObjectStore store) ask,
) async {
  final db = await _open();
  final done = Completer<JSAny?>();
  final web.IDBTransaction transaction;
  try {
    transaction = db.transaction(_store.toJS, mode);
  } catch (_) {
    // The browser closed it on its own: the next call opens another.
    _opening = null;
    rethrow;
  }
  final request = ask(transaction.objectStore(_store));
  transaction.oncomplete = (web.Event _) {
    if (!done.isCompleted) done.complete(request.result);
  }.toJS;
  void failed(web.Event _) {
    if (!done.isCompleted) {
      done.completeError(_refusal(transaction.error ?? request.error));
    }
  }

  transaction.onerror = failed.toJS;
  transaction.onabort = failed.toJS;
  return done.future.timeout(_patience);
}

Future<void> _clearIfOwed() async {
  if (web.window.localStorage.getItem(_owedKey) != null) {
    await clearKeptTextInBrowser();
  }
}

Future<String?> readKeptText(String name) async {
  await _clearIfOwed();
  final value = await _run('readonly', (store) => store.get(name.toJS));
  return value.isA<JSString>() ? (value as JSString).toDart : null;
}

Future<void> writeKeptText(String name, String text) async {
  await _clearIfOwed();
  await _run('readwrite', (store) => store.put(text.toJS, name.toJS));
}

Future<void> deleteKeptText(String name) =>
    _run('readwrite', (store) => store.delete(name.toJS));

Future<void> clearKeptTextInBrowser() async {
  try {
    web.window.localStorage.setItem(_owedKey, '1');
  } catch (e) {
    // Full or refused: only a second try is lost, not this one.
    debugPrint('[Home] Clearing not noted: $e');
  }
  await _run('readwrite', (store) => store.clear());
  web.window.localStorage.removeItem(_owedKey);
}
