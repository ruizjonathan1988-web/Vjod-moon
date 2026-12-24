import 'package:flutter/foundation.dart';

import 'kept_text_io.dart'
    if (dart.library.js_interop) 'kept_text_web.dart'
    as impl;

/// Small texts kept on the device from one launch to the next: a file, or in
/// a browser, which has none, its own database (IndexedDB). All throw when
/// the device refuses; the caller decides what that costs.
abstract final class KeptText {
  @visibleForTesting
  static bool inBrowser = kIsWeb;

  /// Nobody is signed in to this browser any more. A Home still loading as
  /// its viewer left would otherwise write their titles back.
  static bool _signedOut = false;

  /// What was kept under [name], or null.
  static Future<String?> read(String name) => impl.readKeptText(name);

  static Future<void> write(String name, String text) async {
    if (_signedOut) return;
    await impl.writeKeptText(name, text);
  }

  static Future<void> delete(String name) => impl.deleteKeptText(name);

  /// Forgets what the browser kept, and keeps nothing more until [signedIn]:
  /// the next person at this computer must not find what the last one was
  /// watching. An app keeps its files, out of anyone's reach.
  static Future<void> signedOut() async {
    if (!inBrowser) return;
    _signedOut = true;
    await impl.clearKeptTextInBrowser();
  }

  /// To call once the last viewer's Home is gone.
  static void signedIn() => _signedOut = false;

  /// Forgets what the browser kept, whoever is signed in.
  static Future<void> clearBrowser() async {
    if (inBrowser) await impl.clearKeptTextInBrowser();
  }
}
