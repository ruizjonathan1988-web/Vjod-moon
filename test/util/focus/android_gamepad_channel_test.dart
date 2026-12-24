import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/focus/gamepad/android_gamepad_channel.dart';

/// Les places des manettes téléphones, dites à Android.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.moonfin.androidtv/gamepad');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('les places sont transmises telles quelles', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    await AndroidGamepadChannel.setReservedPorts([0, 2]);
    expect(calls.single.method, 'setReservedPorts');
    expect(calls.single.arguments, {
      'ports': [0, 2],
    });
  });

  test('une appli Android qui ne connaît pas l\'appel : aucune erreur', () async {
    // Personne n'attend la réponse : l'erreur partait en faux plantage.
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw MissingPluginException(),
    );
    await expectLater(AndroidGamepadChannel.setReservedPorts([1]), completes);
  });
}
