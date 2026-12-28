import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/home/home_list_moved.dart';

void main() {
  late ScrollController controller;
  late double known;
  late int back;

  setUp(() {
    controller = ScrollController();
    known = 0;
    back = 0;
    controller.addListener(() => known = controller.offset);
  });
  tearDown(() => controller.dispose());

  Widget home({required double height, bool phone = false}) {
    final list = ListView.builder(
      controller: controller,
      itemCount: 10,
      itemBuilder: (_, _) => SizedBox(
        height: 100,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: const [SizedBox(width: 3000)],
        ),
      ),
    );
    return MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: height,
          child: HomeListMoved(
            lastKnownOffset: () => known,
            onBackAtTop: () {
              back++;
              known = 0;
            },
            // The phone layout wraps the list, which starts it again.
            child: phone
                ? RefreshIndicator(onRefresh: () async {}, child: list)
                : list,
          ),
        ),
      ),
    );
  }

  testWidgets('la fenêtre passe au format téléphone : le retour en haut se dit',
      (tester) async {
    await tester.pumpWidget(home(height: 400));
    controller.jumpTo(300);
    await tester.pump();
    expect(back, 0);

    await tester.pumpWidget(home(height: 300, phone: true));
    await tester.pump();
    expect(controller.offset, 0);
    expect(back, 1, reason: 'aucun défilement ne l’a annoncé');

    await tester.pumpWidget(home(height: 400));
    await tester.pump();
    expect(back, 1);
  });

  testWidgets('une rangée qui défile elle-même ne passe pas pour la liste',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: HomeListMoved(
        lastKnownOffset: () => known,
        onBackAtTop: () => back++,
        child: ListView.builder(
          controller: controller,
          itemCount: 40,
          itemBuilder: (_, _) => const SizedBox(
            height: 100,
            child: SingleChildScrollView(child: SizedBox(height: 160)),
          ),
        ),
      ),
    ));
    controller.jumpTo(2000);
    await tester.pump();
    expect(back, 0, reason: 'des rangées naissent, la liste ne remonte pas');
  });

  testWidgets('rien à dire tant que la liste reste où elle était',
      (tester) async {
    await tester.pumpWidget(home(height: 400));
    await tester.pumpWidget(home(height: 300));
    controller.jumpTo(300);
    await tester.pump();
    await tester.pumpWidget(home(height: 350));
    await tester.pump();
    expect(back, 0);
  });
}
