import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/bounded_network_image.dart';
import 'package:moonfin/ui/widgets/image_source.dart';
import 'package:moonfin/ui/widgets/offline_aware_image.dart';

import '../../support/artwork_fixture.dart';

/// Une affiche affichée ne demande plus rien. Un fondu, même invisible (le
/// vide qui tenait sa place), fait redessiner tout l'écran à chaque image
/// tant qu'il dure : avec des affiches qui arrivent une à une, l'Accueil
/// d'une petite box n'était jamais au repos.
void main() {
  late Directory temp;
  const url = 'http://server/Items/1/Images/Primary?maxWidth=420';

  TestWidgetsFlutterBinding.ensureInitialized();
  final imageCache = PaintingBinding.instance.imageCache;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vjod-affiche');
    final png = await writeTestPng(temp, width: 40, height: 60);
    CachedNetworkImageProvider.defaultCacheManager = FakeArtworkCacheManager(png);
    imageCache.clear();
    ArtworkDecode.resetRememberedBounds();
  });

  tearDown(() async {
    imageCache.clear();
    await temp.delete(recursive: true);
  });

  for (final (name, image) in [
    ('BoundedNetworkImage', const BoundedNetworkImage(imageUrl: url)),
    ('OfflineAwareImage', const OfflineAwareImage(imageUrl: url)),
  ]) {
    testWidgets('$name : plus aucune image à dessiner une fois affichée', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(child: SizedBox(width: 40, height: 60, child: image)),
          ),
        );
        // Le décodage se fait dans le moteur : il lui faut du vrai temps.
        bool shown() => tester.widgetList<RawImage>(find.byType(RawImage)).any((i) => i.image != null);
        for (var i = 0; i < 100 && !shown(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
        expect(shown(), isTrue);
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(tester.hasRunningAnimations, isFalse);
    });
  }
}
