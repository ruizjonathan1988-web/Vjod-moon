// « Ok Google, mets Coco sur VJOD » : Android passe la phrase par le canal du
// lanceur. Longtemps écouté sur la télé seulement, il laissait le téléphone
// sur l'Accueil sans rien chercher.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/watch_next_service.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/util/platform_detection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.moonfin.androidtv/watch_next');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
  });

  for (final layout in [InterfaceLayout.phone, InterfaceLayout.tv]) {
    group('${layout.name} :', () {
      setUp(() => PlatformDetection.setInterfaceLayout(layout));

      test('l’appli ouverte par la demande lance la recherche', () async {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'getInitialDeepLink'
              ? 'moonfin://voix?q=coco&lance=1'
              : null,
        );
        final routes = <String>[];
        WatchNextService().startDeepLinkListener(routes.add);
        await pumpEventQueue();
        expect(routes, ['/search?voixcmd=coco&lance=1']);
      });

      test('l’appli déjà ouverte aussi', () async {
        messenger.setMockMethodCallHandler(channel, (_) async => null);
        final routes = <String>[];
        WatchNextService().startDeepLinkListener(routes.add);
        await pumpEventQueue();
        expect(routes, isEmpty);

        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onDeepLink', 'moonfin://voix?q=coco'),
          ),
          (_) {},
        );
        expect(routes, ['/search?voixcmd=coco']);
      });

      test('un partage sans lien ouvre VJOD, qui dit pourquoi rien ne vient', () async {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async =>
              call.method == 'getInitialDeepLink' ? 'moonfin://tvadd' : null,
        );
        final routes = <String>[];
        var unknown = 0;
        WatchNextService().startDeepLinkListener(
          routes.add,
          onUnknown: () => unknown++,
        );
        await pumpEventQueue();
        expect(routes, isEmpty);
        expect(unknown, 1);
      });
    });
  }
}
