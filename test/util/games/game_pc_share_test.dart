// VJOD 5.57 : le « PC de ton pote » est réservé à juan et ava88, et son
// réglage passe par Ma TV de l'un à l'autre.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/freebox_wol.dart';
import 'package:moonfin/util/games/game_pc.dart';
import 'package:moonfin/util/games/game_pc_share.dart';

void main() {
  test('seuls juan et ava88 voient le PC de leur pote', () {
    expect(gamePcAllowedFor('juan'), isTrue);
    expect(gamePcAllowedFor('Juan '), isTrue);
    expect(gamePcAllowedFor('AVA88'), isTrue);
    expect(gamePcAllowedFor('mamie'), isFalse);
    expect(gamePcAllowedFor(''), isFalse);
    expect(gamePcAllowedFor(null), isFalse);
  });

  test('le réglage partagé fait l\'aller-retour par Ma TV', () {
    const shared = GamePcShared(
      pc: GamePcConfig(address: '100.64.1.2', pcName: 'PC-de-Max', sunshineUser: 'max'),
      password: 'secret',
      freebox: FreeboxLink(mac: 'a1:b2:c3:d4:e5:f6', hostName: 'PC-de-Max'),
      freeboxToken: 'jeton',
      at: 1234,
    );
    final back = GamePcShared.fromJson(shared.toJson())!;
    expect(back.pc.address, '100.64.1.2');
    expect(back.pc.sunshineUser, 'max');
    expect(back.password, 'secret');
    expect(back.freebox.mac, 'a1:b2:c3:d4:e5:f6');
    expect(back.freeboxToken, 'jeton');
    expect(back.at, 1234);
    // Rien de réglé chez Ma TV : rien à reprendre.
    expect(GamePcShared.fromJson(<String, dynamic>{}), isNull);
    expect(GamePcShared.fromJson(null), isNull);
  });
}
