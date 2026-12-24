import 'kept_text_io.dart'
    if (dart.library.js_interop) 'kept_text_web.dart'
    as impl;

/// Small texts kept on the device from one launch to the next: a file, or in
/// a browser, which has none, its own database (IndexedDB). Both throw when
/// the device refuses; the caller decides what that costs.
abstract final class KeptText {
  /// What was kept under [name], or null.
  static Future<String?> read(String name) => impl.readKeptText(name);

  static Future<void> write(String name, String text) =>
      impl.writeKeptText(name, text);

  static Future<void> delete(String name) => impl.deleteKeptText(name);

  /// Forgets what the browser kept, on a sign out: the next person at this
  /// computer must not find what the last one was watching. An app keeps its
  /// files, out of anyone's reach.
  static Future<void> clearBrowser() => impl.clearKeptTextInBrowser();
}
