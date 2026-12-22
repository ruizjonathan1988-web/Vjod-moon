import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/vjod/ma_tv_health.dart';
import '../../../di/providers.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../navigation/app_router.dart';
import '../../navigation/destinations.dart';
import '../status_banner_pill.dart';

/// VJOD 5.87 : « Ma TV fait une petite pause », le pendant pour Ma TV du
/// bandeau du serveur (offline_banner.dart). Il reste affiché dans Direct,
/// TV, Replay et Sport tant que Ma TV ne répond pas, passe quelques secondes
/// ailleurs, et ne vient jamais sur un film ou un jeu. Au retour, il le dit et
/// s'en va. Sans focus sur la TV, comme l'autre.
class MaTvPauseBanner extends ConsumerStatefulWidget {
  const MaTvPauseBanner({super.key, this.health, this.pathOf, this.routes});

  final MaTvHealth? health;

  /// L'écran affiché et ce qui prévient quand il change (pour les tests).
  final String Function()? pathOf;
  final Listenable? routes;

  /// Les écrans qui vivent de Ma TV : le bandeau y reste.
  static bool staysOn(String path) =>
      path == Destinations.direct ||
      path == Destinations.sport ||
      path == Destinations.replay ||
      path == Destinations.liveTv ||
      path.startsWith('${Destinations.liveTv}/');

  @override
  ConsumerState<MaTvPauseBanner> createState() => _MaTvPauseBannerState();
}

class _MaTvPauseBannerState extends ConsumerState<MaTvPauseBanner> {
  static const _elsewhere = Duration(seconds: 7);
  static const _backFor = Duration(seconds: 4);

  late final MaTvHealth _health = widget.health ?? MaTvHealth.instance;
  late final Listenable _routes = widget.routes ?? appRouter.routerDelegate;
  Timer? _timer;

  /// Fermé à la main : plus rien jusqu'à la prochaine panne.
  bool _closed = false;

  /// Le passage hors des écrans TV est fini.
  bool _passed = false;

  /// Le bandeau a été vu pendant cette panne : son retour s'annonce.
  bool _seen = false;
  bool _back = false;

  String get _path => widget.pathOf?.call() ?? appRouter.routerDelegate.currentConfiguration.uri.path;

  @override
  void initState() {
    super.initState();
    _health.down.addListener(_onHealth);
    _routes.addListener(_onRoute);
  }

  @override
  void dispose() {
    _health.down.removeListener(_onHealth);
    _routes.removeListener(_onRoute);
    _timer?.cancel();
    super.dispose();
  }

  void _onHealth() {
    if (!mounted) return;
    _timer?.cancel();
    final down = _health.down.value;
    setState(() {
      _back = !down && _seen && !_closed;
      _closed = false;
      _passed = false;
      _seen = false;
    });
    if (down) {
      _timer = Timer(_elsewhere, () {
        if (mounted) setState(() => _passed = true);
      });
    } else if (_back) {
      _timer = Timer(_backFor, () {
        if (mounted) setState(() => _back = false);
      });
    }
  }

  void _onRoute() {
    // Le routeur prévient parfois pendant la construction d'un écran.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (_health.down.value || _back)) setState(() {});
    });
    // Un rappel d'après-image n'en demande pas une à lui seul.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    // Sans réseau ou sans serveur, l'autre bandeau dit déjà tout.
    final reachable = ref.watch(isOnlineProvider) && ref.watch(activeServerReachableProvider);
    final down = _health.down.value;
    if (!reachable || (!down && !_back)) return const SizedBox.shrink();
    final path = _path;
    if (Destinations.isPlayerRoute(path) || Destinations.isSignedOutRoute(path)) return const SizedBox.shrink();
    if (down && (_closed || (_passed && !MaTvPauseBanner.staysOn(path)))) return const SizedBox.shrink();
    if (down) _seen = true;

    final tint = down ? AppColorScheme.statusRequested : AppColorScheme.statusAvailable;
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: StatusBannerPill(
            icon: down ? Icons.tv_off_rounded : Icons.live_tv_rounded,
            tint: tint,
            title: down
                ? vjodText(context, fr: 'Ma TV fait une petite pause', en: 'Ma TV is taking a short break', ru: 'Ma TV ненадолго прервалась', zh: 'Ma TV 暂时休息一下')
                : vjodText(context, fr: 'Ma TV est revenue', en: 'Ma TV is back', ru: 'Ma TV снова работает', zh: 'Ma TV 已恢复'),
            subtitle: down
                ? vjodText(context, fr: 'Les chaînes reviennent toutes seules', en: 'Channels will come back on their own', ru: 'Каналы вернутся сами', zh: '频道会自动恢复')
                : null,
            trailing: [
              if (down && !PlatformDetection.useLeanbackUi)
                IconButton(
                  onPressed: () => setState(() => _closed = true),
                  icon: Icon(Icons.close_rounded, size: 16, color: AppColorScheme.onSurface.withValues(alpha: 0.45)),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
