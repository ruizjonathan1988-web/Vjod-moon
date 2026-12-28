import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/my_requests.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/seerr/en_route_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_journey_bar.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _Jellyfin extends Fake implements MediaServerClient {
  @override
  String get baseUrl => 'https://jelly.test';
}

class _Seerr extends Fake implements SeerrRepository {
  _Seerr(this.requests);
  final List<SeerrRequest> requests;
  bool down = false;

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<SeerrUser> getCurrentUser() async => const SeerrUser(id: 1);

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #getRequests) {
      if (down) return Future<SeerrRequestListResponse>.error(StateError('coupure'));
      return Future.value(SeerrRequestListResponse(results: requests));
    }
    return super.noSuchMethod(call);
  }
}

SeerrRequest _request(
  int id,
  String title,
  int status, {
  int? media,
  int? tmdb,
  List<SeerrDownloadingItem>? downloads,
  List<int> seasons = const [],
}) => SeerrRequest(
  id: id,
  status: status,
  type: seasons.isEmpty ? 'movie' : 'tv',
  updatedAt: DateTime.now().toIso8601String(),
  seasons: [
    for (final n in seasons) SeerrSeasonRequest(id: n, seasonNumber: n, status: status),
  ],
  media: SeerrMedia(
    id: id,
    tmdbId: tmdb,
    title: title,
    status: media,
    mediaAddedAt: media == null ? null : DateTime.now().toIso8601String(),
    downloadStatus: downloads,
  ),
);

final _all = [
  for (var i = 0; i < 6; i++)
    _request(20 + i, 'Arrivé $i', SeerrRequest.statusCompleted, media: SeerrMediaStatus.available),
  _request(1, 'Nuit blanche', SeerrRequest.statusApproved, downloads: const [
    SeerrDownloadingItem(downloadId: 'a', size: 100, sizeLeft: 60),
  ]),
  _request(2, 'Marée haute', SeerrRequest.statusApproved),
  _request(3, 'Les Voisins', SeerrRequest.statusPending, seasons: const [4]),
  _request(4, 'Mille hivers', SeerrRequest.statusDeclined),
];

void main() {
  group('la barre', () {
    test('une couleur par état, et chacune la sienne', () {
      ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
      addTearDown(() => ThemeRegistry.setActiveById(ThemeRegistry.moonfinId));
      final colors = {
        for (final s in [
          MyRequestState.pending,
          MyRequestState.approved,
          MyRequestState.downloading,
          MyRequestState.ready,
          MyRequestState.declined,
        ])
          VjodJourneyBar.colorOf(s),
      };
      expect(colors, hasLength(5));
      // Le rouge vif est réservé à « À demander ».
      expect(colors, isNot(contains(AppColorScheme.accent)));
      expect(
        VjodJourneyBar.colorOf(MyRequestState.downloading, stalled: true),
        VjodJourneyBar.colorOf(MyRequestState.failed),
      );
    });

    test('elle avance d’une étape à l’autre, et le téléchargement entre deux', () {
      double at(MyRequestState s, [double? p]) => VjodJourneyBar.filled(s, p);
      expect(at(MyRequestState.pending), 0.2);
      expect(at(MyRequestState.approved), 0.4);
      expect(at(MyRequestState.downloading), 0.4);
      expect(at(MyRequestState.downloading, 0.5), closeTo(0.6, 0.001));
      expect(at(MyRequestState.downloading, 1), closeTo(0.8, 0.001));
      expect(at(MyRequestState.downloading, 7), closeTo(0.8, 0.001));
      expect(at(MyRequestState.ready), 1);
    });
  });

  Future<_Seerr> open(
    WidgetTester tester, {
    required List<SeerrRequest> requests,
    required Size size,
    bool tv = false,
    bool down = false,
    bool maTv = false,
  }) async {
    final (:prefs, playback: _) = await setUpBottomNav();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    if (tv) {
      await prefs.set(UserPreferences.navbarPosition, NavbarPosition.top);
      PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
      PlatformDetection.setTvMode(true);
    }
    final seerr = _Seerr(requests)..down = down;
    GetIt.instance
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr)
      ..registerSingleton<MediaServerClient>(_Jellyfin());
    if (maTv) {
      await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
        jsonEncode({'url': 'https://ma.test', 'key': 'essai'}),
      );
    }
    addTearDown(() async {
      PlatformDetection.setTvMode(false);
      await tearDownBottomNav();
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const EnRouteScreen(),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return seerr;
  }

  for (final (name, size, tv) in [
    ('la télé', const Size(1150, 647), true),
    ('le Fold fermé', const Size(384, 1400), false),
    ('un petit téléphone', const Size(320, 1400), false),
  ]) {
    testWidgets('sur $name : les prêts d’abord, puis où en est chaque titre', (tester) async {
      await open(tester, requests: _all, size: size, tv: tv);
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.text('Prêts')).dy,
        lessThan(tester.getTopLeft(find.text('En préparation')).dy),
      );
      // Les derniers arrivés seulement.
      expect(find.textContaining('Arrivé'), findsNWidgets(4));
      expect(find.text('40 %'), findsOneWidget);
      expect(find.text('Validé'), findsOneWidget);
      if (tv) {
        final focused = FocusManager.instance.primaryFocus!.context!;
        expect(
          find.descendant(of: find.byWidget(focused.widget), matching: find.text('Arrivé 5')),
          findsOneWidget,
        );
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pump();
      }
      expect(find.text('Demandé'), findsOneWidget);
      expect(find.text('Refusé'), findsOneWidget);
      expect(find.textContaining('Saison 4'), findsOneWidget);
    });
  }

  test('ce que Seerr n’a pas encore vu arriver passe devant les anciens prêts', () {
    final now = DateTime.now();
    final entries = myRequestEntries([..._all.take(5), _all[7]], now: now, limit: 30);
    final fresh = entries.firstWhere((e) => e.media.title == 'Marée haute');
    final out = promoteInLibrary(entries, {fresh.key}, now: now);
    expect(out.first.media.title, 'Marée haute');
    expect(out.map((e) => e.state).toSet(), {MyRequestState.ready});
    expect(out, hasLength(6));
  });

  testWidgets('à la télé, la carte choisie est entière, marge comprise', (tester) async {
    await open(tester, requests: _all, size: const Size(1150, 647), tv: true);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    final chosen = tester.getRect(
      find.byWidget(FocusManager.instance.primaryFocus!.context!.widget),
    );
    expect(chosen.left, greaterThan(20));
    expect(chosen.right, lessThan(1130));
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    final last = tester.getRect(
      find.byWidget(FocusManager.instance.primaryFocus!.context!.widget),
    );
    expect(last.bottom, lessThan(640));
  });

  testWidgets('sans rien de prêt, pas de titre pour rien', (tester) async {
    await open(tester, requests: [_all[7]], size: const Size(1150, 647), tv: true);
    expect(find.text('Marée haute'), findsOneWidget);
    expect(find.text('Prêts'), findsNothing);
    expect(find.text('En préparation'), findsNothing);
  });

  testWidgets('Seerr muet à l’ouverture : on peut réessayer tout de suite', (tester) async {
    final seerr = await open(
      tester,
      requests: _all,
      size: const Size(1150, 647),
      tv: true,
      down: true,
    );
    expect(find.text('Réessayer'), findsOneWidget);
    seerr.down = false;
    await tester.tap(find.text('Réessayer'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Prêts'), findsOneWidget);
  });

  const why = 'nom du fichier différent du titre dans Radarr, à confirmer à la main';
  for (final (name, size, tv) in [
    ('la télé', const Size(1150, 647), true),
    ('le Fold ouvert', const Size(832, 1000), false),
    ('un petit téléphone', const Size(320, 1400), false),
  ]) {
    testWidgets('sur $name : téléchargé mais refusé au rangement, la raison se lit', (tester) async {
      await http.runWithClient(
        () => open(
          tester,
          requests: [
            _request(1, 'Le Noël d’Angela', SeerrRequest.statusApproved, tmdb: 11),
            _request(2, 'La Cage', SeerrRequest.statusApproved, tmdb: 12, seasons: const [2]),
            _request(3, 'Marée haute', SeerrRequest.statusApproved, tmdb: 13),
            _request(4, 'Klaus', SeerrRequest.statusApproved, tmdb: 14),
          ],
          size: size,
          tv: tv,
          maTv: true,
        ),
        () => MockClient((r) async => r.url.path == '/tv/api/downloads'
            ? http.Response.bytes(
                utf8.encode(jsonEncode({
                  'items': [
                    {'type': 'movie', 'tmdb': 11, 'progress': 1, 'blocked': why, 'stored': false},
                    {'type': 'tv', 'tmdb': 12, 'season': 2, 'progress': 1, 'blocked': null, 'stored': true},
                    {'type': 'movie', 'tmdb': 14, 'progress': 1, 'blocked': null, 'stored': true},
                    {'type': 'movie', 'tmdb': 13, 'progress': 0.5, 'blocked': null, 'stored': false},
                  ],
                })),
                200,
              )
            : http.Response('', 404)),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Pas rangé'), findsOneWidget);
      expect(find.text(why), findsOneWidget);
      expect(find.text('100 %'), findsNothing);
      expect(find.text('50 %'), findsOneWidget);
      expect(find.text('Épisodes rangés'), findsOneWidget);
      expect(find.text('Prêts'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Klaus')).dy,
        lessThan(tester.getTopLeft(find.text('Le Noël d’Angela')).dy),
      );
    });
  }
}
