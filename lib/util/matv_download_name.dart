/// Builds a friendly file name for downloading a Ma TV VOD item in the
/// browser, from the item's [title] and the media [url] (used only for the
/// file extension). Pure and web-safe: no dart:io, no platform calls.
///
/// Examples:
///   maTvDownloadName('Denver, le dernier dinosaure', '.../movie/u/p/42.mkv')
///     → 'Denver, le dernier dinosaure.mkv'
///   maTvDownloadName('', '.../movie/u/p/42.mp4') → '42.mp4'
String maTvDownloadName(String title, String url) {
  final ext = maTvUrlExtension(url);
  var base = _sanitize(title);
  if (base.isEmpty) base = _sanitize(_lastPathSegmentWithoutExt(url));
  if (base.isEmpty) base = 'video';
  return ext.isEmpty ? base : '$base.$ext';
}

/// The lowercase file extension of [url] (without the dot), or '' when there
/// is none or it doesn't look like a real extension (too long, query junk).
String maTvUrlExtension(String url) {
  final path = Uri.tryParse(url)?.path ?? url;
  final slash = path.lastIndexOf('/');
  final dot = path.lastIndexOf('.');
  if (dot <= slash || dot == path.length - 1) return '';
  final ext = path.substring(dot + 1).toLowerCase();
  if (ext.length > 5 || !RegExp(r'^[a-z0-9]+$').hasMatch(ext)) return '';
  return ext;
}

String _lastPathSegmentWithoutExt(String url) {
  final path = Uri.tryParse(url)?.path ?? url;
  final slash = path.lastIndexOf('/');
  var seg = slash >= 0 ? path.substring(slash + 1) : path;
  final dot = seg.lastIndexOf('.');
  if (dot > 0) seg = seg.substring(0, dot);
  return seg;
}

/// Removes characters that browsers and file systems dislike, collapses
/// whitespace and caps the length so the saved name stays sensible.
String _sanitize(String s) {
  var out = s
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (out.length > 120) out = out.substring(0, 120).trim();
  return out;
}
