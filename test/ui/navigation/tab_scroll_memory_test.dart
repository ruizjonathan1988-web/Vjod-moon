import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';

class _Page extends StatefulWidget {
  const _Page();
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late final ScrollController scroll = TabScrollMemory.controller('essai');

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(
        controller: scroll,
        children: [for (var i = 0; i < 100; i++) SizedBox(height: 100, child: Text('$i'))],
      );
}

void main() {
  setUp(TabScrollMemory.clear);

  testWidgets('un onglet rouvert reprend sa position', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _Page()));
    final state = tester.state<_PageState>(find.byType(_Page));
    state.scroll.jumpTo(1500);
    await tester.pump();

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(TabScrollMemory.offsetOf('essai'), 1500);

    await tester.pumpWidget(const MaterialApp(home: _Page()));
    final again = tester.state<_PageState>(find.byType(_Page));
    expect(again.scroll.offset, 1500);
  });

  testWidgets('un onglet jamais ouvert part du haut', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _Page()));
    expect(tester.state<_PageState>(find.byType(_Page)).scroll.offset, 0);
  });
}
