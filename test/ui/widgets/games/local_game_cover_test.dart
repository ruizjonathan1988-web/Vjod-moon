import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/games/local_game_thumbnails.dart';
import 'package:moonfin/ui/widgets/games/local_game_cover.dart';

class _FakeThumbnails extends LocalGameThumbnails {
  _FakeThumbnails() : super(fetch: (_) async => Uint8List(0));

  final List<(String, String, String?)> calls = [];

  @override
  Future<File?> thumbnailFor(
    String system,
    String fileNameOrTitle, {
    String? canonicalName,
  }) async {
    calls.add((system, fileNameOrTitle, canonicalName));
    return null;
  }
}

void main() {
  testWidgets('une image locale est affichée sans aucune requête', (
    tester,
  ) async {
    final fake = _FakeThumbnails();
    await tester.pumpWidget(
      MaterialApp(
        home: LocalGameCover(
          system: 'snes',
          title: 'Super Mario World',
          fileName: 'smw.sfc',
          width: 120,
          height: 160,
          localImagePath: '/sdcard/roms/snes/media/smw.png',
          thumbnails: fake,
        ),
      ),
    );
    await tester.pump();

    expect(fake.calls, isEmpty);
    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image;
    final file = provider is ResizeImage ? provider.imageProvider : provider;
    expect(file, isA<FileImage>());
    expect((file as FileImage).file.path, '/sdcard/roms/snes/media/smw.png');
  });

  testWidgets('vignette de remplacement et recherche par nom de fichier puis '
      'par titre', (tester) async {
    final fake = _FakeThumbnails();
    await tester.pumpWidget(
      MaterialApp(
        home: LocalGameCover(
          system: 'segaMD',
          title: 'Sonic',
          fileName: 'sonic1.md',
          width: 120,
          height: 160,
          canonicalName: 'Sonic the Hedgehog (USA, Europe)',
          thumbnails: fake,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Mega Drive'), findsOneWidget);
    expect(find.byIcon(Icons.sports_esports), findsOneWidget);
    expect(fake.calls, [
      ('segaMD', 'sonic1.md', 'Sonic the Hedgehog (USA, Europe)'),
      ('segaMD', 'Sonic', null),
    ]);
  });
}
