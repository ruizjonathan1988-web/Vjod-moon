// « Ton année VJOD » : la musique maison, quand aucun générique n'est
// trouvé sur le serveur. Une boucle originale composée ici même (accords,
// arpèges, basse, batterie, petite mélodie), fabriquée note par note : pas
// de fichier à télécharger, aucun droit à payer.
import 'dart:math' as math;
import 'dart:typed_data';

class VjodYearMusic {
  static const bpm = 112;
  static const rate = 22050;
  static const bars = 8;

  static double get beatSeconds => 60 / bpm;
  static double get loopSeconds => bars * 4 * beatSeconds;

  /// Fréquence d'une note MIDI (69 = la 440).
  static double hz(int midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();

  // Do, Sol, La mineur, Fa : deux fois, la mélodie arrive au second tour.
  static const _chords = [
    [60, 64, 67], [55, 59, 62], [57, 60, 64], [53, 57, 60],
    [60, 64, 67], [55, 59, 62], [57, 60, 64], [53, 57, 60],
  ];

  // Mélodie (note MIDI, début en croches, durée en croches), mesures 5 à 8.
  static const _melody = [
    (76, 32, 2), (79, 34, 2), (81, 36, 3), (79, 39, 1), (76, 40, 4), (74, 44, 2), (72, 46, 2),
    (74, 48, 2), (76, 50, 2), (79, 52, 4), (76, 56, 4), (77, 60, 2), (76, 62, 2),
  ];

  /// La boucle, en WAV mono 16 bits.
  static Uint8List wav() {
    final n = (loopSeconds * rate).round();
    final mix = Float64List(n);
    final beat = beatSeconds;
    final eighth = beat / 2;
    final sixteenth = beat / 4;
    var seed = 12345;
    double noise() {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 0x3fffffff - 1;
    }

    void add(double start, double length, double Function(double t) voice) {
      final a = (start * rate).round();
      final b = math.min(n, ((start + length) * rate).round());
      for (var i = a; i < b; i++) {
        mix[i] += voice((i - a) / rate);
      }
    }

    for (var bar = 0; bar < bars; bar++) {
      final t0 = bar * 4 * beat;
      final chord = _chords[bar];
      // Nappe douce.
      for (final note in chord) {
        final f = hz(note);
        add(t0, 4 * beat, (t) {
          final env = math.min(1.0, t / 0.4) * math.min(1.0, (4 * beat - t) / 0.3);
          return 0.045 * env * (math.sin(2 * math.pi * f * t) + 0.3 * math.sin(4 * math.pi * f * t));
        });
      }
      // Arpèges en doubles croches, une octave au-dessus.
      final arp = [chord[0], chord[1], chord[2], chord[1], chord[0] + 12, chord[2], chord[1], chord[2]];
      for (var k = 0; k < 16; k++) {
        final f = hz(arp[k % arp.length] + 12);
        add(t0 + k * sixteenth, sixteenth * 1.8, (t) {
          final env = math.exp(-t * 14);
          return 0.07 * env * (math.sin(2 * math.pi * f * t) + 0.25 * math.sin(6 * math.pi * f * t));
        });
      }
      // Basse en croches.
      final bass = hz(chord[0] - 24);
      for (var k = 0; k < 8; k++) {
        add(t0 + k * eighth, eighth * 0.9, (t) {
          final env = math.exp(-t * 5) * math.min(1.0, t / 0.005);
          final p = 2 * math.pi * bass * t;
          return 0.16 * env * (math.sin(p) + 0.35 * math.sin(2 * p) + 0.12 * math.sin(3 * p));
        });
      }
      // Batterie : grosse caisse sur les temps, claquement sur 2 et 4,
      // charleston à contretemps.
      for (var k = 0; k < 4; k++) {
        add(t0 + k * beat, 0.35, (t) {
          final f = 50 + 90 * math.exp(-t * 30);
          return 0.5 * math.exp(-t * 9) * math.sin(2 * math.pi * f * t);
        });
        if (k.isOdd) add(t0 + k * beat, 0.2, (t) => 0.16 * math.exp(-t * 22) * noise());
        add(t0 + k * beat + eighth, 0.06, (t) => 0.06 * math.exp(-t * 70) * noise());
      }
    }
    // La mélodie.
    for (final (note, at, len) in _melody) {
      final f = hz(note);
      final d = len * eighth;
      add(at * eighth, d, (t) {
        final env = math.min(1.0, t / 0.02) * math.exp(-t * 1.6) * math.min(1.0, (d - t) / 0.05);
        final vib = 1 + 0.004 * math.sin(2 * math.pi * 5.5 * t);
        final p = 2 * math.pi * f * vib * t;
        return 0.12 * env * (math.sin(p) + 0.4 * math.sin(2 * p) + 0.15 * math.sin(3 * p));
      });
    }

    var peak = 0.0;
    for (final v in mix) {
      peak = math.max(peak, v.abs());
    }
    final gain = peak <= 0 ? 0.0 : 0.8 / peak;
    final bytes = ByteData(44 + n * 2);
    void ascii(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        bytes.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    bytes.setUint32(4, 36 + n * 2, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little); // PCM
    bytes.setUint16(22, 1, Endian.little); // mono
    bytes.setUint32(24, rate, Endian.little);
    bytes.setUint32(28, rate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    bytes.setUint32(40, n * 2, Endian.little);
    for (var i = 0; i < n; i++) {
      bytes.setInt16(44 + i * 2, (mix[i] * gain * 32767).round().clamp(-32768, 32767), Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}
