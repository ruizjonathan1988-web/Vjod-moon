import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/preference/game_requests_preferences.dart';
import 'package:moonfin/ui/screens/settings/game_requests_config_screen.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin_design/moonfin_design.dart';

class _MockPrefs extends Mock implements GameRequestsPreferences {}

void main() {
  /// SeerrNG réglé à la main, puis « Délier ». [maTv] : Ma TV sait s'en
  /// charger.
  Future<void> unlink(WidgetTester tester, {required bool maTv}) async {
    await GetIt.instance.reset();
    addTearDown(GetIt.instance.reset);
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    final prefs = _MockPrefs();
    var manual = true;
    when(() => prefs.baseUrl)
        .thenAnswer((_) => manual ? 'https://seerrng.exemple' : '');
    when(() => prefs.apiKey).thenAnswer((_) => manual ? 'cle' : '');
    when(() => prefs.suggestedUrl).thenReturn('');
    when(() => prefs.isManual).thenAnswer((_) => manual);
    when(() => prefs.usesMaTv).thenAnswer((_) => !manual && maTv);
    when(() => prefs.clear()).thenAnswer((_) async {
      manual = false;
    });
    GetIt.instance.registerSingleton<GameRequestsPreferences>(prefs);
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        home: const GameRequestsConfigScreen(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Délier'));
    await tester.pump();
    await tester.pump();
    verify(() => prefs.clear()).called(1);
  }

  testWidgets('délier avec Ma TV : VJOD passe par elle, et le dit', (
    tester,
  ) async {
    await unlink(tester, maTv: true);
    expect(find.textContaining('plus lié'), findsNothing);
    expect(
      find.text('Réglage à la main effacé : VJOD passe maintenant par Ma TV.'),
      findsOneWidget,
    );
  });

  testWidgets('délier sans Ma TV : plus lié sur cet appareil', (tester) async {
    await unlink(tester, maTv: false);
    expect(
      find.text('SeerrNG n’est plus lié sur cet appareil.'),
      findsOneWidget,
    );
  });
}
