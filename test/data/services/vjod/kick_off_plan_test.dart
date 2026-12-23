// Les alertes de coup d'envoi posées sur le téléphone : suivre, ne plus
// suivre, match décalé, redémarrage.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/vjod/kick_off_plan.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _start = DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000);
final _before = _start.subtract(const Duration(hours: 3));

SportEvent _match({String state = 'pre', DateTime? start, String? channel = 'canal'}) => SportEvent.fromJson({
  'id': '1',
  'sport': 'football',
  'comp': 'Ligue 1',
  'home': 'Paris SG',
  'away': 'Marseille',
  'start': (start ?? _start).millisecondsSinceEpoch ~/ 1000,
  'state': state,
  'chans': [
    if (channel != null) {'id': channel, 'name': channel},
  ],
});

const _asked = SportsChoices(reminders: {'1'});
const _nothing = SportsChoices();

void main() {
  Map<String, KickOffMark> posted() => {'1': KickOffMark.of(_match())};

  test('une alerte déjà posée ne se repose pas', () {
    final p = kickOffPlan(posted(), [_match()], _before, _asked);
    expect(p.add, isEmpty);
    expect(p.cancel, isEmpty);
    expect(p.keep.keys, ['1']);
  });

  test('« Ne plus me prévenir » sur le dernier match suivi retire l’alerte, même sans réseau', () {
    final p = kickOffPlan(posted(), const [], _before, _nothing);
    expect(p.cancel, ['1']);
    expect(p.keep, isEmpty);
  });

  test('couper le Sport retire les alertes', () {
    final p = kickOffPlan(posted(), [_match()], _before, const SportsChoices(on: false, reminders: {'1'}));
    expect(p.cancel, ['1']);
  });

  test('suivre, ne plus suivre, suivre à nouveau : l’alerte est reposée', () {
    final off = kickOffPlan(posted(), [_match()], _before, _nothing);
    expect(off.cancel, ['1']);
    final on = kickOffPlan(off.keep, [_match()], _before, _asked);
    expect(on.add.single.id, '1');
  });

  test('un match décalé, ou une chaîne trouvée plus tard, change l’alerte', () {
    final later = _match(start: _start.add(const Duration(minutes: 100)));
    final p = kickOffPlan(posted(), [later], _before, _asked);
    expect(p.add, [later]);
    expect(p.keep['1']!.start, later.start);
    final noChannel = {'1': KickOffMark.of(_match(channel: null))};
    expect(kickOffPlan(noChannel, [_match()], _before, _asked).add, hasLength(1));
  });

  test('un match reporté à plus tard que prévu ne sonne pas à l’ancienne heure', () {
    final p = kickOffPlan(posted(), [_match(start: _start.add(const Duration(days: 7)))], _before, _asked);
    expect(p.cancel, ['1']);
    expect(p.keep, isEmpty);
  });

  test('l’heure passée, la source dit encore « à venir » : l’alerte affichée reste, et compte comme annoncée', () {
    final p = kickOffPlan(posted(), [_match()], _start.add(const Duration(minutes: 1)), _asked);
    expect(p.cancel, isEmpty);
    expect(p.add, isEmpty);
    expect(p.keep.keys, ['1']);
    final live = kickOffPlan(p.keep, [_match(state: 'live')], _start.add(const Duration(minutes: 4)), _asked);
    expect(live.keep.keys, ['1'], reason: 'pas de deuxième annonce');
  });

  test('un match parti en avance laisse la place à l’annonce immédiate', () {
    final p = kickOffPlan(posted(), [_match(state: 'live')], _before, _asked);
    expect(p.cancel, ['1']);
    expect(p.keep, isEmpty);
  });

  test('la mémoire se vide : match terminé, ou trop vieux', () {
    final end = _start.add(const Duration(hours: 2));
    expect(kickOffPlan(posted(), [_match(state: 'end')], end, _asked).keep, isEmpty);
    expect(kickOffPlan(posted(), const [], _start.add(const Duration(hours: 13)), _asked).keep, isEmpty);
  });

  test('un match absent de la liste reste programmé tant qu’il est suivi', () {
    expect(kickOffPlan(posted(), const [], _before, _asked).keep.keys, ['1']);
    expect(kickOffPlan(posted(), const [], _before, const SportsChoices(teams: ['Marseille'])).keep.keys, ['1']);
    expect(kickOffPlan(posted(), const [], _before, const SportsChoices(teams: ['Lyon'])).cancel, ['1']);
  });

  test('à l’ouverture, tout ce qui est voulu est reposé (téléphone redémarré)', () {
    final p = kickOffPlan(posted(), [_match()], _before, _asked, repost: true);
    expect(p.add.single.id, '1');
    expect(p.cancel, isEmpty);
  });

  test('la mémoire se relit, et une mémoire abîmée est vide', () {
    final back = readKickOffMarks(writeKickOffMarks(posted()));
    expect(back['1']!.sameAlert(KickOffMark.of(_match())), isTrue);
    expect(back['1']!.home, 'Paris SG');
    expect(readKickOffMarks(null), isEmpty);
    expect(readKickOffMarks('abîmé'), isEmpty);
    expect(readKickOffMarks('{"1": 3}'), isEmpty);
  });

  test('« Me prévenir » et « Suivre » préviennent tout de suite, avec le match touché', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    final seen = <SportEvent?>[];
    SportsChoices.onFollowChanged = seen.add;
    addTearDown(() {
      SportsChoices.onFollowChanged = null;
      return GetIt.instance.reset();
    });
    final e = _match();
    await SportsChoices.toggleReminder(e.id, event: e);
    await SportsChoices.toggleTeam('Marseille');
    await SportsChoices.setOn(false);
    expect(seen, [e, null, null]);
    expect(SportsChoices.read().reminders, {'1'});
  });

  test('Android repose les alertes après un redémarrage', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
    expect(manifest, contains('ScheduledNotificationBootReceiver'));
    expect(manifest, contains('android.intent.action.BOOT_COMPLETED'));
    // Reposer aussi à chaque mise à jour ferait sonner les vieux matchs que
    // l'ancienne version a laissés, avant que VJOD ait pu les oublier.
    expect(manifest, isNot(contains('MY_PACKAGE_REPLACED')));
  });
}
