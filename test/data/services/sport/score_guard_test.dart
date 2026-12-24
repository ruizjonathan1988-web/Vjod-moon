// VJOD 5.77 : « Zéro spoiler ».
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/score_guard.dart';
import 'package:moonfin/data/services/sport/sport_hub.dart';
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';

final _kick = DateTime(2026, 12, 21, 21, 0);

SportEvent _match({String state = 'live'}) => SportEvent(
  id: '7',
  sport: 'football',
  sportName: 'Football',
  competition: 'Ligue 1',
  country: 'France',
  home: 'Paris SG',
  away: 'Marseille',
  start: _kick,
  state: state,
  score: const ['2', '1'],
  minute: 63,
  odds: const {'1': 1.2, '2': 9},
  last: SportMoment(text: 'But de Marseille', at: _kick, minute: 60),
  channels: const [SportChannel(id: 'canal', number: 4, name: 'Canal+')],
);

MaTvRecording _rec({
  String chan = 'canal',
  String title = 'Soirée foot',
  String status = 'recording',
  Duration from = const Duration(minutes: -5),
  Duration to = const Duration(hours: 2, minutes: 30),
}) => MaTvRecording(
  id: 'ab12',
  channelId: chan,
  channelName: chan,
  title: title,
  start: _kick.add(from),
  end: _kick.add(to),
  status: status,
);

void main() {
  test('un match enregistré cache son score, ses buts, ses cotes et sa minute', () {
    final guard = ScoreGuard(recordings: [_rec()]);
    final e = guard.safe(_match());
    expect(e.hidden, isTrue);
    expect(e.scoreText, isEmpty);
    expect(e.last, isNull);
    expect(e.odds, isEmpty);
    expect(e.channels.single.id, 'canal');
    expect(sportLiveLine(e, _kick), 'En direct · score caché');
  });

  test('liste des enregistrements pas encore lue : le score attend', () {
    MaTvRecorder.last = null;
    addTearDown(() => MaTvRecorder.last = null);
    expect(ScoreGuard.read().hides(_match()), isTrue);
    expect(ScoreGuard.read().hides(_match(state: 'post')), isTrue);
    expect(ScoreGuard.read().hides(_match(state: 'pre')), isFalse);
    MaTvRecorder.last = const MaTvRecordings();
    expect(ScoreGuard.read().hides(_match()), isFalse);
  });

  test('sans enregistrement, ou réglage coupé : le score se montre', () {
    expect(const ScoreGuard().safe(_match()).scoreText, '2 – 1');
    expect(ScoreGuard(on: false, recordings: [_rec()]).hides(_match()), isFalse);
    expect(ScoreGuard(recordings: [_rec(status: 'failed')]).hides(_match()), isFalse);
  });

  test('vu, ou score demandé : le score revient', () {
    expect(ScoreGuard(recordings: [_rec()], shown: const {'rec:ab12'}).hides(_match()), isFalse);
    expect(ScoreGuard(recordings: [_rec()], shown: const {'match:7'}).hides(_match()), isFalse);
  });

  test('le même match enregistré sur une autre chaîne compte aussi', () {
    expect(recordingHoldsMatch(_rec(chan: 'bein', title: 'Paris SG – Marseille'), _match()), isTrue);
    expect(recordingHoldsMatch(_rec(chan: 'bein'), _match()), isFalse);
  });

  test('le programme d’avant ou d’après sur la chaîne ne cache rien', () {
    expect(recordingHoldsMatch(_rec(from: const Duration(hours: -2), to: const Duration(minutes: 5)), _match()), isFalse);
    expect(recordingHoldsMatch(_rec(from: const Duration(hours: 2), to: const Duration(hours: 4)), _match()), isFalse);
  });

  test('vu aux neuf dixièmes de l’enregistrement', () {
    final r = _rec(from: Duration.zero, to: const Duration(minutes: 100));
    expect(recordingSeenAt(r, const Duration(minutes: 45)), isFalse);
    expect(recordingSeenAt(r, const Duration(minutes: 91)), isTrue);
  });

  test('« À revoir » : le score quitte le titre, le reste ne bouge pas', () {
    expect(titleWithoutScore('PSG 2-1 OM'), 'PSG – OM');
    expect(titleWithoutScore('PSG 2 - 1 OM'), 'PSG – OM');
    expect(titleWithoutScore('Toulouse – Leinster (27-24)'), 'Toulouse – Leinster');
    for (final same in [
      'PSG – OM',
      'Ligue 1 2026-27 : PSG – OM',
      'Saison 26-27',
      'Top 14 - 15e journée',
      'Formule 1 - 24 Heures',
      'UFC 320',
      'Match de 20:45',
      '2026-12-21 PSG – OM',
    ]) {
      expect(titleWithoutScore(same), same);
    }
  });
}
