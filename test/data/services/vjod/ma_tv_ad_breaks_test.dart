import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv_ad_breaks.dart';
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Duration s(int n) => Duration(seconds: n);
  final sure = MaTvAdBreak(s(600), s(840), sure: true);
  final unsure = MaTvAdBreak(s(2000), s(2060));

  test('les coupures lues dans la réponse de Ma TV', () {
    MaTvRecording rec(Map<String, Object?> more) =>
        MaTvRecording.fromJson({'id': 'a', 'status': 'done', 'size': 1, ...more})!;
    final r = rec({
      'ads_state': 'done',
      'ads': [
        {'s': 600.5, 'e': 840, 'sure': true},
        {'s': 900, 'e': 800},
        'n’importe quoi',
      ],
    });
    expect(r.ads, hasLength(1));
    expect(r.ads.single.start, const Duration(milliseconds: 600500));
    expect(r.ads.single.sure, isTrue);
    expect(r.adsPending, isFalse);
    expect(rec({'ads_state': 'running'}).adsPending, isTrue);
    expect(rec({'ads_state': 'none'}).adsPending, isFalse);
    expect(rec({}).ads, isEmpty, reason: 'Ma TV pas encore à jour');
    expect(rec({}).adsPending, isFalse);
  });

  test('une coupure sûre est sautée une seule fois', () {
    final k = MaTvAdSkipper([sure, unsure]);
    expect(k.take(s(599)), isNull);
    expect(k.take(s(600)), sure);
    expect(k.take(s(601)), isNull, reason: '« Revoir » la laisse passer');
    expect(k.at(s(601)), sure, reason: 'mais le bouton reste');
    expect(k.at(s(840)), isNull);
  });

  test('une coupure pas sûre est proposée, jamais sautée', () {
    final k = MaTvAdSkipper([sure, unsure]);
    expect(k.take(s(2010)), isNull);
    expect(k.at(s(2010)), unsure);
  });

  test('réglage sur non : tout est proposé', () async {
    final k = MaTvAdSkipper([sure], auto: false);
    expect(k.take(s(700)), isNull);
    expect(k.at(s(700)), sure);
    SharedPreferences.setMockInitialValues({});
    expect(await MaTvAdSkipSetting.get(), isTrue);
    await MaTvAdSkipSetting.set(false);
    expect(await MaTvAdSkipSetting.get(), isFalse);
  });

  test('le numéro de l’enregistrement et la durée dite', () {
    expect(recordingIdOfUrl('https://x.fr/iptv/tv/rec/ab12.ts?k=1'), 'ab12');
    expect(recordingIdOfUrl('https://x.fr/tv/replay/tf1.ts?start=1'), isNull);
    expect(adBreakLength(s(45)), '45 s');
    expect(adBreakLength(s(240)), '4 min');
  });
}
