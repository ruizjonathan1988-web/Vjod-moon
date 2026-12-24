// « Débrancher » RomM : la clé de l'appareil s'efface, mais Ma TV peut
// reprendre la main. L'écran doit dire lequel des deux.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/games/romm_settings_screen.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:moonfin/util/games/romm.dart';
import 'package:moonfin/util/games/romm_service.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// RomM branché avec la clé de cet appareil, puis « Débrancher ». [maTv] :
  /// Ma TV a RomM elle aussi.
  Future<void> debrancher(WidgetTester tester, {required bool maTv}) async {
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    GameLists.clear();
    RommStore.forgetMaTvProbe();
    // Les parties en attente ne sont pas l'affaire de ces tests.
    RommGamesApi.savesWaiting = false;
    SharedPreferences.setMockInitialValues({
      'vjod_romm': const RommConfig(
        address: 'https://romm.exemple/romm',
        userName: 'essai',
      ).encode(),
      // Déjà vu ici par Ma TV : un essai sans réponse la laisse branchée.
      if (maTv) 'vjod_romm_par_ma_tv': true,
    });
    FlutterSecureStorage.setMockInitialValues({
      'vjod_romm_token': 'rmm_jeton_essai',
    });
    RommStore.relayOf = (_) => maTv
        ? (url: 'https://matv.exemple/tv/api/svc/cle/romm', key: 'cle')
        : null;
    addTearDown(() {
      RommStore.relayOf = (_) => null;
      RommStore.forgetMaTvProbe();
    });
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // La barre d'attente tourne sans fin : pas de pumpAndSettle.
    Future<void> laisserFinir() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(LinearProgressIndicator), findsNothing);
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        home: const RommSettingsScreen(),
      ),
    );
    await laisserFinir();
    expect(RommStore.viaMaTv, isFalse);
    await tester.tap(find.text('Débrancher'));
    await laisserFinir();
  }

  testWidgets('débrancher avec Ma TV : VJOD passe par elle, et le dit', (
    tester,
  ) async {
    await debrancher(tester, maTv: true);
    expect(RommStore.viaMaTv, isTrue);
    expect(find.textContaining('RomM est débranché'), findsNothing);
    expect(
      find.text(
        'La clé de cet appareil est effacée : VJOD passe maintenant par '
        'Ma TV.',
      ),
      findsOneWidget,
    );
    expect(find.text('Ouvrir RomM'), findsOneWidget);
  });

  testWidgets('débrancher sans Ma TV : RomM n\'est plus branché', (
    tester,
  ) async {
    await debrancher(tester, maTv: false);
    expect(RommStore.configured, isFalse);
    expect(find.textContaining('RomM est débranché'), findsOneWidget);
    expect(find.text('Brancher RomM'), findsOneWidget);
  });
}
