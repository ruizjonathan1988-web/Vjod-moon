/// Le lecteur des films et séries de Ma TV a les mêmes réglages que celui du
/// serveur : vitesse, minuterie de sommeil (vjod_sleep_timer.dart), cadrage
/// et infos. Ici, ce qui se calcule sans écran, pour les tests.
library;

import '../data/services/vjod/iptv_episodes.dart' show cleanEpisodeTitle;
import '../data/services/vjod/iptv_progress.dart' show IptvWatch;

/// Les vitesses proposées, de la plus lente à la plus rapide.
const List<double> vjodSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// « Normale », ou « ×1,25 » à la française.
String speedLabel(double speed) {
  if ((speed - 1).abs() < 0.001) return 'Normale';
  var t = speed.toStringAsFixed(2);
  t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '×${t.replaceAll('.', ',')}';
}

/// La qualité d'image d'après sa hauteur : « 4K », « 1080p », « 720p »…
String pictureLabel(int? height) {
  final h = height ?? 0;
  if (h <= 0) return 'inconnue';
  if (h >= 2000) return '4K';
  if (h >= 1000) return '1080p';
  if (h >= 700) return '720p';
  return '${h}p';
}

String _clock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// L'heure de fin à la vitesse en cours, « 23:40 » ; null sans durée.
String? endsAtLabel(Duration position, Duration duration, DateTime now, {double speed = 1}) {
  if (duration <= Duration.zero || position >= duration) return null;
  final s = speed <= 0 ? 1.0 : speed;
  final left = Duration(milliseconds: ((duration - position).inMilliseconds / s).round());
  final end = now.add(left);
  return '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
}

/// Les lignes de la fenêtre « Infos » : (libellé, valeur), sans les vides.
List<(String, String)> playerInfoLines({
  required String title,
  required String engine,
  required int? height,
  required String audio,
  required String subtitles,
  required Duration position,
  required Duration duration,
  required double speed,
  required DateTime now,
}) {
  final end = endsAtLabel(position, duration, now, speed: speed);
  return [
    if (title.isNotEmpty) ('Titre', title),
    ('Image', pictureLabel(height)),
    if (audio.isNotEmpty) ('Audio', audio),
    ('Sous-titres', subtitles.isEmpty ? 'Désactivés' : subtitles),
    if (duration > Duration.zero) ('Position', '${_clock(position)} / ${_clock(duration)}'),
    if (end != null) ('Fin prévue', 'à $end'),
    ('Vitesse', speedLabel(speed)),
    ('Lecteur', engine),
  ];
}

/// Le titre du lecteur, comme sur le serveur : (en grand, ligne dessous).
/// Un épisode : la série, puis « Saison 1 · Épisode 2 · titre ». Un film
/// « Dune · Français · 4K » : « Dune », puis « Français · 4K ».
(String, String) osdTitleParts(
  String title, {
  IptvWatch? watch,
  required String Function(int) season,
  required String Function(int) episode,
}) {
  final parts = title.split(' · ');
  final w = watch;
  if (w != null && w.isSeries) {
    final ep = cleanEpisodeTitle(w.epName, series: w.name, number: w.episode);
    return (
      w.name.isNotEmpty ? w.name : parts.first,
      [
        if (w.season > 0) season(w.season),
        if (w.episode > 0) episode(w.episode),
        if (ep.isNotEmpty && !ep.startsWith('Épisode')) ep,
      ].join(' · '),
    );
  }
  if (parts.length > 1) return (parts.first, parts.skip(1).join(' · '));
  return (title.isEmpty ? (w?.name ?? '') : title, '');
}
