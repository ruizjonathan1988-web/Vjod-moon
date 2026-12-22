import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv_health.dart';
import 'package:moonfin/di/providers.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/vjod/ma_tv_pause_banner.dart';

void main() {
  const pause = 'Ma TV fait une petite pause';
  late ValueNotifier<String> path;
  late MaTvHealth health;
  late bool there;

  Future<void> show(WidgetTester tester, {bool server = true}) async {
    there = false;
    health = MaTvHealth(whileDown: const Duration(minutes: 1));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        isOnlineProvider.overrideWithValue(true),
        activeServerReachableProvider.overrideWithValue(server),
      ],
      child: MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: MaTvPauseBanner(health: health, pathOf: () => path.value, routes: path)),
      ),
    ));
    health.failed(() async => there);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
  }

  Future<void> goTo(WidgetTester tester, String to) async {
    path.value = to;
    await tester.pump();
    await tester.pump();
  }

  testWidgets('VJOD 5.87 : reste dans Direct, puis annonce le retour', (tester) async {
    path = ValueNotifier('/direct');
    await show(tester);
    expect(find.text(pause), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(pause), findsOneWidget);

    there = true;
    await tester.pump(const Duration(seconds: 31));
    await tester.pump();
    expect(find.text(pause), findsNothing);
    expect(find.text('Ma TV est revenue'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Ma TV est revenue'), findsNothing);
  });

  testWidgets('passe quelques secondes ailleurs, jamais sur un film', (tester) async {
    path = ValueNotifier('/home');
    await show(tester);
    expect(find.text(pause), findsOneWidget);
    await goTo(tester, '/player/video');
    expect(find.text(pause), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await goTo(tester, '/home');
    expect(find.text(pause), findsNothing);
    await goTo(tester, '/live-tv/guide');
    expect(find.text(pause), findsOneWidget);
    health.answered();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('se tait quand c’est tout le serveur qui est en pause', (tester) async {
    path = ValueNotifier('/direct');
    await show(tester, server: false);
    expect(find.text(pause), findsNothing);
    health.answered();
    await tester.pump(const Duration(seconds: 5));
  });
}
