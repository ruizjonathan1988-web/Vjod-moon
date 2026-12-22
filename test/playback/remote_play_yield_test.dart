import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/remote_play_yield.dart';

class _Player extends StatefulWidget {
  const _Player();

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  @override
  void initState() {
    super.initState();
    RemotePlayYield.attach(this);
  }

  @override
  void dispose() {
    RemotePlayYield.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('TF1'));
}

void main() {
  testWidgets('VJOD 5.87 : un film envoyé ferme la chaîne et sa fenêtre, pas l’accueil', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const Scaffold(body: Text('Accueil'))));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _Player())));
    await tester.pumpAndSettle();
    unawaited(showDialog<void>(context: nav.currentContext!, builder: (_) => const Text('Sources')));
    await tester.pumpAndSettle();
    expect(find.text('Sources'), findsOneWidget);

    unawaited(RemotePlayYield.closeAll());
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Sources'), findsNothing);
    expect(find.text('TF1'), findsNothing);
    expect(find.text('Accueil'), findsOneWidget);
  });
}
