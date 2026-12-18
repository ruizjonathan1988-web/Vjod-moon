import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc.dart';
import 'package:moonfin/util/games/game_pc_apps.dart';
import 'package:moonfin/util/games/game_pc_presence.dart';

void main() {
  test('Android : Moonlight et Tailscale par le magasin, ici', () {
    final apps = gamePcApps(android: true);
    final here = apps.where((a) => a.place == GamePcAppPlace.here).toList();
    expect(here.map((a) => a.name), ['Moonlight', 'Tailscale']);
    expect(here.every((a) => a.fromStore), isTrue);
    expect(here.first.androidPackages, moonlightPackages);
    expect(here.last.androidPackages, tailscalePackages);
  });

  test('ailleurs (web, PC) : la page de téléchargement', () {
    final here = gamePcApps(android: false)
        .where((a) => a.place == GamePcAppPlace.here);
    expect(here.any((a) => a.fromStore), isFalse);
    expect(here.every((a) => a.url.startsWith('https://')), isTrue);
  });

  test('PC du pote : Sunshine et Tailscale, et le message avec les liens', () {
    final pc = gamePcApps(android: true)
        .where((a) => a.place == GamePcAppPlace.friendPc)
        .toList();
    expect(pc.map((a) => a.name), ['Sunshine', 'Tailscale']);
    expect(pc.any((a) => a.fromStore), isFalse);
    final message = gamePcFriendMessage();
    expect(message, contains(sunshineUrl));
    expect(message, contains(tailscaleWindowsUrl));
    // Sans Ma TV 3.129 : pas de détecteur dans le message.
    expect(message, isNot(contains('PowerShell')));
  });

  test('le message au pote donne aussi la ligne du détecteur sur place', () {
    const url = 'https://seedbox.example/iptv/tv/api/pc_ami/etat?j=Ab_-9';
    final message = gamePcFriendMessage(detectorUrl: url);
    expect(message, contains(sunshineUrl));
    expect(message, contains(gamePcDetectorCommand(url)));
    expect(message, contains(gamePcDetectorCommand(url, retirer: true)));
  });
}
