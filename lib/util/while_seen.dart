import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Ce qu'une page refait toute seule, seulement tant qu'on la voit.
///
/// Les onglets s'empilent : une page quittée reste en vie sous les suivantes,
/// et sous le film qu'on lance ensuite. Ses minuteries continuaient
/// d'interroger la seedbox pour un écran que personne ne regarde. Ce qui tombe
/// pendant que la page est couverte, ou l'appli en arrière-plan, est fait une
/// seule fois, au retour.
class WhileSeen with WidgetsBindingObserver {
  WhileSeen() {
    WidgetsBinding.instance.addObserver(this);
  }

  ValueListenable<TickerModeData>? _page;
  final _owed = <VoidCallback>{};
  final _timers = <Timer>[];
  bool _disposed = false;

  /// À appeler dans `didChangeDependencies`. Flutter coupe les animations
  /// d'une page couverte par une autre, mais pas sous une simple fenêtre :
  /// c'est exactement « la page se voit ».
  void follow(BuildContext context) {
    final page = TickerMode.getValuesNotifier(context);
    if (identical(page, _page)) return;
    _page?.removeListener(_catchUp);
    _page = page..addListener(_catchUp);
  }

  /// La page est à l'écran, et l'appli devant.
  bool get seen =>
      (_page?.value.enabled ?? true) && SchedulerBinding.instance.framesEnabled;

  /// Fait [work] maintenant si la page se voit, sinon une fois au retour.
  void run(VoidCallback work) {
    if (seen) {
      _owed.remove(work);
      work();
    } else {
      _owed.add(work);
    }
  }

  /// Fait [work] tous les [period], de la même façon.
  void every(Duration period, VoidCallback work) =>
      _timers.add(Timer.periodic(period, (_) => run(work)));

  /// Un instant plus tard : le signal arrive pendant que Flutter redessine,
  /// où une page n'a pas le droit de changer.
  void _catchUp() {
    if (_owed.isEmpty) return;
    scheduleMicrotask(() {
      if (_disposed || !seen) return;
      final owed = _owed.toList();
      _owed.clear();
      for (final work in owed) {
        work();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _catchUp();

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _page?.removeListener(_catchUp);
    for (final timer in _timers) {
      timer.cancel();
    }
  }
}
