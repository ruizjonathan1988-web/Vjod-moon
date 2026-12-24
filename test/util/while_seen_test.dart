import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/while_seen.dart';

/// Un onglet qui interroge la seedbox toutes les 45 s.
class _Tab extends StatefulWidget {
  const _Tab(this.ask, {this.onState});

  final VoidCallback ask;
  final ValueChanged<_TabState>? onState;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  final whileSeen = WhileSeen();

  @override
  void initState() {
    super.initState();
    widget.onState?.call(this);
    whileSeen.every(const Duration(seconds: 45), _ask);
  }

  /// Comme une vraie page : elle se redessine avec ce qu'elle a lu.
  void _ask() => setState(widget.ask);

  void reload() => whileSeen.run(_ask);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    whileSeen.follow(context);
  }

  @override
  void dispose() {
    whileSeen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  testWidgets('un onglet recouvert ne demande plus rien, et se rattrape une fois au retour', (tester) async {
    var first = 0;
    var second = 0;
    late _TabState tab;
    await tester.pumpWidget(
      MaterialApp(home: _Tab(() => first++, onState: (s) => tab = s)),
    );
    await tester.pump(const Duration(seconds: 46));
    expect(first, 1);

    // L'onglet suivant, puis le film, se posent par-dessus.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => _Tab(() => second++)));
    await tester.pumpAndSettle();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 45));
    }
    tab.reload();
    expect(first, 1);
    expect(second, 20);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(first, 2);
    await tester.pump(const Duration(seconds: 46));
    expect(first, 3);
  });

  testWidgets('une simple fenêtre posée dessus n\'arrête rien', (tester) async {
    var asked = 0;
    await tester.pumpWidget(MaterialApp(home: _Tab(() => asked++)));
    showDialog<void>(
      context: tester.element(find.byType(_Tab)),
      builder: (_) => const AlertDialog(title: Text('Fenêtre')),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 46));
    expect(asked, 1);
  });

  testWidgets('l\'appli en arrière-plan ne demande rien non plus', (tester) async {
    var asked = 0;
    await tester.pumpWidget(MaterialApp(home: _Tab(() => asked++)));
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 10));
    expect(asked, 0);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(asked, 1);
  });
}
