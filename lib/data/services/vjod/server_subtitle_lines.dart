// Les répliques d'un sous-titre du serveur, pour le caler sur celle qu'on
// entend (subtitle_line_picker.dart). Jellyfin rend tout sous-titre texte en
// SRT, même rangé dans le fichier du film ; pas ceux qui sont des images.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../util/vjod_log.dart';
import 'iptv_subtitles.dart';

const _textCodecs = {'srt', 'subrip', 'vtt', 'webvtt', 'ass', 'ssa', 'mov_text', 'ttml', 'text'};

/// Le serveur sait-il rendre les répliques de cette piste ?
bool serverSubtitleHasLines(Map<String, dynamic> stream) =>
    stream['Index'] is int && _textCodecs.contains('${stream['Codec']}'.toLowerCase());

Uri serverSubtitleLinesUrl({
  required String baseUrl,
  required String itemId,
  required String mediaSourceId,
  required int index,
  String? token,
}) {
  final url = Uri.parse(
    '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/Videos/${Uri.encodeComponent(itemId)}/'
    '${Uri.encodeComponent(mediaSourceId)}/Subtitles/$index/0/Stream.srt',
  );
  return token == null || token.isEmpty ? url : url.replace(queryParameters: {'ApiKey': token});
}

/// Les répliques, ou null si le serveur ne les donne pas. Une piste rangée
/// dans un gros fichier demande au serveur de le lire en entier : c'est long.
Future<SubtitleCues?> fetchServerSubtitleLines(Uri url, {http.Client? client}) async {
  try {
    final r = await (client?.get(url) ?? http.get(url)).timeout(const Duration(seconds: 90));
    if (r.statusCode != 200) {
      vjodLogError('Serveur : répliques du sous-titre', 'HTTP ${r.statusCode}');
      return null;
    }
    final cues = SubtitleCues.parse(utf8.decode(r.bodyBytes, allowMalformed: true));
    return cues.all.isEmpty ? null : cues;
  } catch (e) {
    vjodLogError('Serveur : répliques du sous-titre', e.runtimeType);
    return null;
  }
}
