import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/stall_memory.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';

TvSource src(String key, int rank, {bool? ok, bool taken = false, bool duplicate = false}) => TvSource(
    key: key, rank: rank, provider: 'p', streamName: 's', quality: 'HD',
    ok: ok, takenElsewhere: taken, duplicate: duplicate);

void main() {
  final t0 = DateTime(2026, 12, 9, 21, 10);
  final all = [src('a', 1), src('b', 2), src('c', 3), src('d', 4, ok: false), src('e', 5, taken: true)];

  test('a source that stuttered rests, the others are tried in order', () {
    final m = StallMemory();
    m.remember('cs360', 'a', t0);
    final next = m.candidates('cs360', all, 'a', t0);
    expect(next.sources.map((s) => s.key), ['b', 'c']);
    expect(next.retry, isFalse);
  });

  test('match night: all stuttered, the oldest is tried again instead of giving up', () {
    final m = StallMemory();
    m.remember('cs360', 'b', t0);
    m.remember('cs360', 'a', t0.add(const Duration(minutes: 2)));
    m.remember('cs360', 'c', t0.add(const Duration(minutes: 4)));
    final next = m.candidates('cs360', all, 'c', t0.add(const Duration(minutes: 5)));
    expect(next.retry, isTrue);
    expect(next.sources.map((s) => s.key), ['b']);
  });

  test('after 10 minutes a source may be tried again', () {
    final m = StallMemory();
    m.remember('cs360', 'b', t0);
    expect(m.resting('cs360', 'b', t0.add(const Duration(minutes: 9))), isTrue);
    expect(m.resting('cs360', 'b', t0.add(const Duration(minutes: 10))), isFalse);
    expect(m.resting('tf1', 'b', t0), isFalse, reason: 'per channel');
  });

  test('nothing that cannot be opened: failed, full elsewhere, duplicate', () {
    final m = StallMemory();
    final next = m.candidates('x', [src('a', 1), src('d', 2, ok: false), src('e', 3, taken: true),
      src('f', 4, duplicate: true)], 'a', t0);
    expect(next.sources, isEmpty);
    expect(next.retry, isFalse);
  });

  test('a stutter lowers the ceiling for 15 minutes only', () {
    MaTvDevice.resetForTest(kbps: 20000);
    MaTvDevice.lowerTo(4500, now: t0);
    MaTvDevice.lowerTo(6000, now: t0.add(const Duration(minutes: 1)));
    expect(MaTvDevice.bandwidth(now: t0.add(const Duration(minutes: 14))), 4500);
    expect(MaTvDevice.bandwidth(now: t0.add(const Duration(minutes: 15))), 20000);
    MaTvDevice.resetForTest();
  });
}
