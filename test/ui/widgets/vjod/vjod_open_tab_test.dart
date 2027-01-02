// « Haut », depuis une page : la télécommande arrive sur l'onglet ouvert, pas
// toujours sur « Accueil ».
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/sport_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/navigation_layout.dart';
import 'package:moonfin/ui/widgets/top_toolbar.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../bottom_nav/bottom_nav_fakes.dart';

class _Plugin extends ChangeNotifier implements PluginSyncService {
  @override
  bool get seerrAvailable => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sport extends Fake implements SportPreferences {
  @override
  bool get isConfigured => true;
}

void main() {
  setUp(() async {
    await setUpBottomNav();
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    GetIt.instance
      ..unregister<PluginSyncService>()
      ..registerSingleton<PluginSyncService>(_Plugin())
      ..registerSingleton<SportPreferences>(_Sport());
  });
  tearDown(tearDownBottomNav);

  Future<FocusNode> open(WidgetTester tester, String route) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final button = FocusNode(debugLabel: 'page');
    addTearDown(button.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TopToolbar(activeRoute: route),
              Padding(
                padding: const EdgeInsets.only(left: 190, top: 40),
                child: Focus(focusNode: button, child: const SizedBox(width: 80, height: 40)),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    button.requestFocus();
    await tester.pump();
    return button;
  }

  String? held() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets('la flèche haut arrive sur l’onglet ouvert', (tester) async {
    await open(tester, Destinations.sport);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(held(), 'TopToolbarOpenTab');
  });

  testWidgets('le raccourci des pages y mène aussi', (tester) async {
    await open(tester, Destinations.sport);
    NavigationLayout.focusNavbarNotifier.value!();
    await tester.pump();
    expect(held(), 'TopToolbarOpenTab');
  });

  testWidgets('sans onglet ouvert, on retombe sur Accueil', (tester) async {
    await open(tester, Destinations.search);
    NavigationLayout.focusNavbarNotifier.value!();
    await tester.pump();
    expect(held(), 'TopToolbarHome');
  });

  testWidgets('rendre la main à l’avatar ne passe pas par l’onglet', (tester) async {
    await open(tester, Destinations.sport);
    final avatar = FocusManager.instance.rootScope.descendants
        .firstWhere((n) => n.debugLabel == 'TopToolbarSettings');
    avatar.requestFocus();
    await tester.pump();
    expect(held(), 'TopToolbarSettings');
  });
}
