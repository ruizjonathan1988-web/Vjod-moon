// Annuler une demande : l'appli ne dit « annulée » que si elle l'est, et
// prévient quand le téléchargement peut continuer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/seerr/seerr_error.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/seerr_cancel_download.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/data/viewmodels/seerr_media_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/widgets/seerr/seerr_cancel_request_dialog.dart';

class _FakeSeerr extends Fake implements SeerrRepository {
  Object? refusal;

  /// Les demandes refusées : celle-ci et les suivantes.
  int refusedFrom = 0;

  /// Quelqu'un d'autre l'a demandé aussi.
  bool second = false;

  /// La première demande est acceptée.
  bool approved = false;

  /// La version russe est demandée aussi.
  bool russian = false;

  /// Où en est chaque version.
  int status = 2;
  int? status4k;

  SeerrMovieDetails get _details => SeerrMovieDetails(
    id: 42,
    title: 'Dune',
    mediaInfo: SeerrMediaInfo(
      status: status,
      status4k: status4k,
      requests: [
        SeerrRequest(id: 7, status: approved || russian ? SeerrRequest.statusApproved : SeerrRequest.statusPending, type: 'movie', is4k: false, requestedBy: const SeerrUser(id: 1)),
        if (second)
          const SeerrRequest(id: 8, status: SeerrRequest.statusApproved, type: 'movie', is4k: false, requestedBy: SeerrUser(id: 2)),
        if (russian)
          const SeerrRequest(id: 9, status: SeerrRequest.statusApproved, type: 'movie', is4k: true, requestedBy: SeerrUser(id: 1)),
      ],
    ),
  );

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<Map<String, dynamic>> getPublicSettings() async => const {};

  @override
  Future<SeerrUser> getCurrentUser() async => const SeerrUser(id: 1, permissions: 2);

  @override
  Future<(SeerrMovieDetails, bool)> getMovieDetailsWithWatchlist(int tmdbId) async => (_details, false);

  @override
  Future<SeerrMovieDetails> getMovieDetails(int tmdbId) async => _details;

  @override
  Future<void> declineRequest(int requestId) async {}

  @override
  Future<void> deleteRequest(int requestId) async {
    if (refusal case final refusal? when requestId >= refusedFrom) throw refusal;
    ForYouService.instance.forgetRequest(requestId);
  }
}

class _FakePrefs extends Fake implements SeerrPreferences {}

void main() {
  late _FakeSeerr seerr;

  setUp(() async {
    await GetIt.instance.reset();
    seerr = _FakeSeerr();
    SeerrCancelDownload.serverOf = () => const TvSourcesServer(url: 'https://exemple.test/iptv', key: 'K');
    SeerrCancelDownload.httpClient = MockClient((_) async => http.Response('{"downloads":1}', 200));
  });

  tearDown(() {
    SeerrCancelDownload.serverOf = () => MaTvClient().server;
    SeerrCancelDownload.httpClient = null;
  });

  /// Ouvre la fenêtre d'annulation et confirme.
  Future<SeerrMediaDetailViewModel> cancel(WidgetTester tester) async {
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Builder(builder: (context) {
        page = context;
        return const SizedBox();
      })),
    ));
    await vm.load('42', 'movie');
    showSeerrCancelRequestDialog(context: page, vm: vm, is4k: false);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextButton).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return vm;
  }

  /// Le message part tout seul : on le laisse finir, puis la fiche se ferme.
  Future<void> finish(WidgetTester tester, SeerrMediaDetailViewModel vm) async {
    vm.dispose();
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets('Seerr refuse : la demande n’est pas dite annulée', (tester) async {
    seerr.refusal = const SeerrRequestException(SeerrRequestErrorKind.permission);
    final vm = await cancel(tester);
    expect(find.text('La demande n’a pas été annulée'), findsOneWidget);
    expect(find.text('Seerr ne t’autorise pas à l’annuler.'), findsOneWidget);
    await finish(tester, vm);
  });

  testWidgets('le téléchargement n’a pas pu être arrêté : on le dit', (tester) async {
    seerr.approved = true;
    SeerrCancelDownload.httpClient = MockClient((_) async => http.Response('erreur', 500));
    final vm = await cancel(tester);
    expect(find.text('Demande annulée'), findsOneWidget);
    expect(find.textContaining('il peut continuer'), findsOneWidget);
    await finish(tester, vm);
  });

  testWidgets('la version russe est encore demandée : Ma TV n’arrête rien, et on le dit', (tester) async {
    seerr.russian = true;
    var asked = 0;
    SeerrCancelDownload.httpClient = MockClient((_) async {
      asked++;
      return http.Response('{"downloads":1}', 200);
    });
    final vm = await cancel(tester);
    expect(asked, 0);
    expect(find.text('Demande annulée'), findsOneWidget);
    expect(find.textContaining('L’autre version est encore demandée'), findsOneWidget);
    await finish(tester, vm);
  });

  testWidgets('tout s’est bien passé : pas d’alerte', (tester) async {
    final vm = await cancel(tester);
    expect(find.textContaining('annulée'), findsNothing);
    await finish(tester, vm);
  });

  test('la version déjà là ne retient rien, celle annulée non plus', () async {
    seerr.russian = true;
    final asked = <Object?>[];
    SeerrCancelDownload.httpClient = MockClient((r) async {
      asked.add(r.body);
      return http.Response('{"downloads":1}', 200);
    });
    Future<SeerrCancelOutcome> cancelled(int id, {int hd = 3, int uhd = 3}) async {
      asked.clear();
      seerr
        ..status = hd
        ..status4k = uhd;
      final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
      addTearDown(vm.dispose);
      await vm.load('42', 'movie');
      return vm.cancelRequests([id]);
    }

    // 7 : la française, 9 : la russe.
    expect(await cancelled(9, hd: SeerrMediaStatus.available), SeerrCancelOutcome.cancelled);
    expect(asked, hasLength(1));
    expect(await cancelled(7, uhd: SeerrMediaStatus.available), SeerrCancelOutcome.cancelled);
    expect(asked, hasLength(1));
    expect(await cancelled(9, uhd: SeerrMediaStatus.available), SeerrCancelOutcome.otherVersionStillWanted);
    expect(await cancelled(7, hd: SeerrMediaStatus.available), SeerrCancelOutcome.otherVersionStillWanted);
    expect(asked, isEmpty);
  });

  test('annulée avant d’être acceptée : Ma TV en panne n’inquiète pas', () async {
    SeerrCancelDownload.httpClient = MockClient((_) async => http.Response('erreur', 500));
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    expect(await vm.cancelRequests([7]), SeerrCancelOutcome.cancelled);
  });

  test('« Annuler » du message après une demande reçoit le vrai résultat', () async {
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    expect(await vm.cancelRequests([7]), SeerrCancelOutcome.cancelled);
    seerr.refusal = Exception('coupure');
    seerr.refusedFrom = 8;
    expect(await vm.cancelRequests([7, 8]), SeerrCancelOutcome.partlyCancelled);
    expect(vm.state.requestError, isNotNull);
    seerr.refusedFrom = 0;
    expect(await vm.cancelRequests([7]), SeerrCancelOutcome.failed);
  });

  test('demande annulée : l’Accueil ne dit plus « Demandé »', () async {
    final service = ForYouService.instance..reset();
    addTearDown(service.reset);
    service.markRequested('movie', 42);
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    final before = service.requestedChanges.value;
    await vm.cancelRequests([7]);
    expect(service.requestedKeys, isEmpty);
    expect(service.requestedChanges.value, greaterThan(before));
  });

  test('demande annulée : une liste lue avant ne dit plus « Demandé »', () async {
    final service = ForYouService.instance..reset();
    addTearDown(service.reset);
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    await vm.cancelRequests([7]);
    expect(service.shownStatus(SeerrMediaStatus.pending, 'movie', 42), isNull);
    // Déjà là : il le reste. Redemandé : il le redevient.
    expect(
      service.shownStatus(SeerrMediaStatus.available, 'movie', 42),
      SeerrMediaStatus.available,
    );
    service.markRequested('movie', 42);
    expect(
      service.shownStatus(SeerrMediaStatus.pending, 'movie', 42),
      SeerrMediaStatus.pending,
    );
  });

  test('redemandé ailleurs : la fiche relue le dit, les listes aussi', () async {
    final service = ForYouService.instance..reset();
    addTearDown(service.reset);
    service.forgetRequested('movie', 42);
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    expect(
      service.shownStatus(SeerrMediaStatus.pending, 'movie', 42),
      SeerrMediaStatus.pending,
    );
  });

  test('demande refusée depuis la fiche : plus « Demandé »', () async {
    final service = ForYouService.instance..reset();
    addTearDown(service.reset);
    service.markRequested('movie', 42);
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    await vm.declineRequest(7);
    expect(service.shownStatus(null, 'movie', 42), isNull);
  });

  test('une demande sur deux annulée : le titre reste demandé', () async {
    final service = ForYouService.instance..reset();
    addTearDown(service.reset);
    service.markRequested('movie', 42, requestId: 7);
    seerr.second = true;
    final vm = SeerrMediaDetailViewModel(seerr, _FakePrefs());
    addTearDown(vm.dispose);
    await vm.load('42', 'movie');
    await vm.cancelRequests([7]);
    expect(service.requestedKeys, {'movie:42'});
  });
}
