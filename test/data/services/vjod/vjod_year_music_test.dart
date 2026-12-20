// « Ton année VJOD » : la musique maison, une boucle WAV fabriquée note par note.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/vjod_year_music.dart';

void main() {
  test('un vrai fichier WAV, de la bonne durée, qui n’est pas muet', () {
    final wav = VjodYearMusic.wav();
    final b = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(b.getUint32(24, Endian.little), VjodYearMusic.rate);
    final samples = b.getUint32(40, Endian.little) ~/ 2;
    expect(samples / VjodYearMusic.rate, closeTo(VjodYearMusic.loopSeconds, 0.01));
    expect(VjodYearMusic.loopSeconds, closeTo(17.14, 0.01));
    var peak = 0;
    var loud = 0;
    for (var i = 0; i < samples; i++) {
      final v = b.getInt16(44 + i * 2, Endian.little).abs();
      if (v > peak) peak = v;
      if (v > 1000) loud++;
    }
    expect(peak, inInclusiveRange(25000, 27000)); // 80 % du maximum
    expect(loud / samples, greaterThan(0.2));
    // Toujours la même musique.
    expect(VjodYearMusic.wav(), wav);
  });

  test('les notes', () {
    expect(VjodYearMusic.hz(69), 440);
    expect(VjodYearMusic.hz(81), closeTo(880, 0.001));
  });
}
