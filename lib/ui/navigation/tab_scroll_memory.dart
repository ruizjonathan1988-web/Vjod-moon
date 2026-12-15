import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../util/platform_detection.dart';

/// VJOD 5.36 : chaque onglet garde sa position. Quand on revient sur Films,
/// Explorer, Bientôt, Direct, Sport ou En route, la page reprend là où on
/// l'avait laissée au lieu de repartir du haut.
///
/// La position est retenue pour la durée de la session (pas sur le disque).
class TabScrollMemory {
  TabScrollMemory._();

  static final Map<String, double> _offsets = <String, double>{};

  /// Un contrôleur qui démarre à la dernière position connue de [key] et la
  /// retient en partant. L'écran le crée dans son état et le libère.
  static ScrollController controller(String key) =>
      _RememberingScrollController(key);

  @visibleForTesting
  static double? offsetOf(String key) => _offsets[key];

  @visibleForTesting
  static void remember(String key, double offset) => _offsets[key] = offset;

  @visibleForTesting
  static void clear() => _offsets.clear();
}

/// Une liste que la molette peut faire défiler sur le web même quand rien
/// sous le pointeur ne prend le tour (voir [WebWheelFallback]).
class WheelTargetScrollController extends ScrollController {
  WheelTargetScrollController({super.keepScrollOffset});

  static final List<WheelTargetScrollController> _attached =
      <WheelTargetScrollController>[];

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    _attached
      ..remove(this)
      ..add(this);
  }

  @override
  void detach(ScrollPosition position) {
    super.detach(position);
    if (!hasClients) _attached.remove(this);
  }
}

class _RememberingScrollController extends WheelTargetScrollController {
  _RememberingScrollController(this.key) : super(keepScrollOffset: false);

  final String key;

  @override
  double get initialScrollOffset => TabScrollMemory._offsets[key] ?? 0;

  @override
  void detach(ScrollPosition position) {
    if (position.hasPixels) TabScrollMemory._offsets[key] = position.pixels;
    super.detach(position);
  }
}

/// VJOD 5.36 : sur le web, un tour de molette que personne n'a pris (le
/// pointeur au-dessus d'une rangée, d'une image ou d'un titre) fait défiler
/// la liste principale de la page au lieu de se perdre.
///
/// Elle ne prend que les tours laissés par tout ce qui est en dessous : une
/// rangée qui défile d'elle-même défile toujours une seule fois.
class WebWheelFallback extends StatefulWidget {
  final Widget child;

  const WebWheelFallback({super.key, required this.child});

  @override
  State<WebWheelFallback> createState() => _WebWheelFallbackState();
}

class _WebWheelFallbackState extends State<WebWheelFallback> {
  /// La dernière liste attachée sous cette page, pas celle d'une page
  /// recouverte.
  WheelTargetScrollController? get _target {
    for (final c in WheelTargetScrollController._attached.reversed) {
      if (c.positions.length != 1) continue;
      final ctx = c.position.context.storageContext;
      if (!ctx.mounted) continue;
      if (ctx.findAncestorStateOfType<_WebWheelFallbackState>() == this) {
        return c;
      }
    }
    return null;
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      if (event is! PointerScrollEvent || !mounted) return;
      final delta = event.scrollDelta.dy;
      if (delta == 0) return;
      final controller = _target;
      if (controller == null) return;
      final position = controller.position;
      final target = (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (target == position.pixels) return;
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!PlatformDetection.isWeb) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: _onSignal,
      child: widget.child,
    );
  }
}
