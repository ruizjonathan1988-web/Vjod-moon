import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/web_decode_efficiency.dart';
import 'package:moonfin/playback/web_playback_capabilities_model.dart';

// Safari sur un Mac : canPlayType dit oui à tout, HEVC 10 bits et HDR compris.
final _safariMac = WebPlaybackCapabilities.conservative.copyWith(
  supportsAvc: true,
  avcMainLevel: 52,
  supportsHevc: true,
  supportsHevcMain10: true,
  hevcMainLevel: 153,
  supportsHevcHdr10: true,
  supportsHevcHdr10Plus: true,
  supportsHevcDolbyVision: true,
  supportsDvProfile5: true,
  supportsDvProfile8: true,
  supportsAv1: true,
  supportsAv1Main10: true,
  supportsAv1Hdr10: true,
  isSafari: true,
  isMacOS: true,
);

const _puce = WebDecodeVerdict(
  supported: true,
  smooth: true,
  powerEfficient: true,
);
const _processeurQuiSuit = WebDecodeVerdict(
  supported: true,
  smooth: true,
  powerEfficient: false,
);
const _processeurQuiRame = WebDecodeVerdict(
  supported: true,
  smooth: false,
  powerEfficient: false,
);

void main() {
  test('sans réponse du navigateur, rien ne change', () {
    final out = applyWebDecodeVerdicts(_safariMac, WebDecodeVerdicts.none);
    expect(identical(out, _safariMac), isTrue);
  });

  test('ordinateur récent (tout à la puce) : rien ne change', () {
    final out = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(
        hevc1080: _puce,
        hevc2160: _puce,
        hevcMain10_1080: _puce,
        hevcMain10_2160: _puce,
        av1_1080: _puce,
        av1_2160: _puce,
        avc2160: _puce,
      ),
    );
    expect(out.supportsHevc, isTrue);
    expect(out.supportsHevcMain10, isTrue);
    expect(out.maxResolutionHevcWidth, 0);
    expect(out.maxResolutionAvcWidth, 0);
    expect(out.supportsAv1, isTrue);
    expect(out.maxResolutionAv1Width, 0);
  });

  test('Mac de 2016 : HEVC 8 bits à la puce en 1080p, 4K et 10 bits au '
      'processeur → HEVC 10 bits retiré, HEVC limité au 1080p', () {
    final out = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(
        hevc1080: _puce,
        hevc2160: _processeurQuiSuit,
        hevcMain10_1080: _processeurQuiRame,
        hevcMain10_2160: _processeurQuiRame,
        avc2160: _puce,
      ),
    );
    expect(out.supportsHevc, isTrue);
    expect(out.supportsHevcMain10, isFalse);
    expect(out.supportsHevcHdr10, isFalse);
    expect(out.supportsHevcDolbyVision, isFalse);
    expect(out.supportsDvProfile8, isFalse);
    expect(out.maxResolutionHevcWidth, 1920);
    expect(out.maxResolutionHevcHeight, 1080);
    // Le H.264, ce que le serveur envoie à la place, reste entier.
    expect(out.supportsAvc, isTrue);
    expect(out.maxResolutionAvcWidth, 0);
  });

  test('HEVC qui rame même en 1080p : HEVC retiré en entier', () {
    final out = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(hevc1080: _processeurQuiRame),
    );
    expect(out.supportsHevc, isFalse);
    expect(out.supportsHevcMain10, isFalse);
    expect(out.hevcMainLevel, 0);
    expect(out.supportsHevcHdr10, isFalse);
    expect(out.supportsDvProfile5, isFalse);
  });

  test('le processeur suffit en 1080p : seul le 4K est limité', () {
    final out = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(
        hevc1080: _processeurQuiSuit,
        hevcMain10_1080: _processeurQuiSuit,
        hevc2160: _puce,
        hevcMain10_2160: _processeurQuiSuit,
      ),
    );
    expect(out.supportsHevc, isTrue);
    expect(out.supportsHevcMain10, isTrue);
    expect(out.maxResolutionHevcWidth, 1920);
  });

  test('AV1 : retiré s\'il rame en 1080p, limité s\'il rame en 4K', () {
    final retire = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(av1_1080: _processeurQuiRame),
    );
    expect(retire.supportsAv1, isFalse);
    expect(retire.supportsAv1Main10, isFalse);
    expect(retire.supportsAv1Hdr10, isFalse);

    final limite = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(av1_1080: _puce, av1_2160: _processeurQuiSuit),
    );
    expect(limite.supportsAv1, isTrue);
    expect(limite.maxResolutionAv1Width, 1920);
    expect(limite.maxResolutionAv1Height, 1080);
  });

  test('H.264 4K au processeur : limité au 1080p, jamais retiré', () {
    final out = applyWebDecodeVerdicts(
      _safariMac,
      const WebDecodeVerdicts(avc2160: _processeurQuiRame),
    );
    expect(out.supportsAvc, isTrue);
    expect(out.maxResolutionAvcWidth, 1920);
    expect(out.maxResolutionAvcHeight, 1080);
  });

  test('une limite déjà plus basse est gardée', () {
    final out = applyWebDecodeVerdicts(
      _safariMac.copyWith(
        maxResolutionHevcWidth: 1280,
        maxResolutionHevcHeight: 720,
      ),
      const WebDecodeVerdicts(hevc1080: _puce, hevc2160: _processeurQuiSuit),
    );
    expect(out.maxResolutionHevcWidth, 1280);
    expect(out.maxResolutionHevcHeight, 720);
  });

  test('ne rallume jamais un format éteint', () {
    final sansHevc = _safariMac.copyWith(
      supportsHevc: false,
      supportsHevcMain10: false,
    );
    final out = applyWebDecodeVerdicts(
      sansHevc,
      const WebDecodeVerdicts(hevc1080: _puce, hevcMain10_1080: _puce),
    );
    expect(out.supportsHevc, isFalse);
    expect(out.supportsHevcMain10, isFalse);
    expect(out.maxResolutionHevcWidth, 0);
  });

  test('les réponses sont rangées sous le bon nom', () {
    final verdicts = webDecodeVerdictsFrom({
      for (final key in webDecodeProbes.keys) key: _processeurQuiRame,
    });
    expect(verdicts.hevc1080, same(_processeurQuiRame));
    expect(verdicts.hevc2160, same(_processeurQuiRame));
    expect(verdicts.hevcMain10_1080, same(_processeurQuiRame));
    expect(verdicts.hevcMain10_2160, same(_processeurQuiRame));
    expect(verdicts.av1_1080, same(_processeurQuiRame));
    expect(verdicts.av1_2160, same(_processeurQuiRame));
    expect(verdicts.avc2160, same(_processeurQuiRame));
    expect(webDecodeProbes, hasLength(7));
  });

  test('copyWith garde tout ce qui n\'est pas donné', () {
    final copie = _safariMac.copyWith(supportsVp9: true);
    expect(copie.supportsVp9, isTrue);
    expect(copie.supportsHevcMain10, isTrue);
    expect(copie.isSafari, isTrue);
    expect(copie.maxStreamingBitrate, 120000000);
  });
}
