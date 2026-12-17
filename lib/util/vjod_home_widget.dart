import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform_detection.dart';

/// VJOD 5.54 : le widget « Ce soir » du téléphone (Android) montre la
/// proposition de la Une. VJOD l'écrit ici, le widget la relit.
class VjodHomeWidget {
  VjodHomeWidget._();

  static const _channel = MethodChannel('vjod/matv');
  static String? _last;

  /// [title] : le titre proposé ; [line] : « Film · 2024 · Comédie ».
  static Future<void> publish(String title, String line) async {
    if (!PlatformDetection.isAndroid || PlatformDetection.isTV) return;
    final key = '$title|$line';
    if (title.trim().isEmpty || key == _last) return;
    _last = key;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('vjod_widget_title', title.trim());
      await prefs.setString('vjod_widget_line', line.trim());
      await _channel.invokeMethod<void>('refreshWidget');
    } catch (_) {
      // Pas de widget posé, ou vieille version : rien à faire.
    }
  }
}

/// La ligne sous le titre : « Film · 2024 » ou « Série ».
String widgetLine({required bool series, int? year, String? genre}) => [
      series ? 'Série' : 'Film',
      if (year != null && year > 0) '$year',
      if (genre != null && genre.trim().isNotEmpty) genre.trim(),
    ].join(' · ');
