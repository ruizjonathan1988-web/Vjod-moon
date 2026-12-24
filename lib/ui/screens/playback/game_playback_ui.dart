import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/games/game_exit_notice.dart';
import '../../../util/games/romm_service.dart';
import '../../../util/system_ui.dart';
import '../../navigation/app_router.dart';
import '../../widgets/floating_notification.dart';

/// Wraps an index-driven game menu selection, including reverse navigation.
///
/// Game overlays intentionally do not use Flutter focus because their game
/// surface may be a platform view or a native texture. Both playback backends
/// therefore drive their menus with an integer selection.
int wrapGamePlaybackMenuSelection(int current, int delta, int itemCount) {
  if (itemCount <= 0) return 0;
  return ((current + delta) % itemCount + itemCount) % itemCount;
}

/// Scrolls an index-driven menu row into view without taking focus from the
/// active game surface.
void ensureGamePlaybackMenuSelectionVisible(
  ScrollController controller,
  int index, {
  required double rowExtent,
}) {
  if (!controller.hasClients) return;
  final position = controller.position;
  final top = index * rowExtent;
  final bottom = top + rowExtent;
  var target = position.pixels;
  if (top < position.pixels) {
    target = top;
  } else if (bottom > position.pixels + position.viewportDimension) {
    target = bottom - position.viewportDimension;
  }
  target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
  if (target == position.pixels) return;
  controller.animateTo(
    target,
    duration: const Duration(milliseconds: 150),
    curve: Curves.easeOut,
  );
}

/// Centers an index-driven menu row after returning from a nested editor.
void centerGamePlaybackMenuSelection(
  ScrollController controller,
  int index, {
  required double rowExtent,
}) {
  if (!controller.hasClients) return;
  final position = controller.position;
  final target = (index * rowExtent) -
      (position.viewportDimension - rowExtent) / 2;
  final clampedTarget = target
      .clamp(position.minScrollExtent, position.maxScrollExtent)
      .toDouble();
  if ((clampedTarget - position.pixels).abs() < 0.5) return;
  controller.animateTo(
    clampedTarget,
    duration: const Duration(milliseconds: 150),
    curve: Curves.easeOut,
  );
}

/// Displays a short non-blocking playback failure message. [now] puts it ahead
/// of the ones still waiting for their turn.
void showGamePlaybackMessage(
  BuildContext context,
  String message, {
  Duration duration = const Duration(seconds: 3),
  bool now = false,
}) {
  final messenger = ScaffoldMessenger.of(context);
  if (now) messenger.clearSnackBars();
  messenger.showSnackBar(SnackBar(content: Text(message), duration: duration));
}

/// La fin d'une sauvegarde encore en route quand le joueur a quitté sans
/// l'attendre. La fiche du jeu ne demande qu'une fois, au retour : l'écran déjà
/// parti ([gone]), la phrase passe par-dessus la page où on est. [refused] :
/// VJOD n'a pas voulu remplacer la sauvegarde d'avant (voir [UnreadSaveGuard]).
void sayLateSaveEnd({
  required String gameId,
  required bool saved,
  required bool romm,
  required bool gone,
  bool refused = false,
}) {
  final failure = refused
      ? 'Ta partie n\'a pas été sauvegardée : ta sauvegarde d\'avant est gardée.'
      : 'Ta partie n\'a pas pu être sauvegardée.';
  if (!gone) {
    if (!saved) GameExitNotice.keep(gameId, failure);
    return;
  }
  final message = !saved
      ? failure
      : romm
      ? RommGamesApi.takeKeptNotice()
      : null;
  final context = appRouter.routerDelegate.navigatorKey.currentContext;
  if (message == null || context == null || !context.mounted) return;
  FloatingNotification.show(
    context,
    'Jeux',
    message,
    null,
    icon: Icons.sports_esports_rounded,
  );
}

/// La sauvegarde rangée que le joueur n'a pas reprise : ce qu'on sait d'elle au
/// moment d'en enregistrer une autre par-dessus.
enum UnreadSave {
  /// Il n'y en a pas : rien à perdre.
  absent,

  /// Toujours pas de réponse : la remplacer l'effacerait à l'aveugle.
  silent,

  /// Elle est là, et le joueur ne l'a pas reprise.
  back;

  /// La phrase à montrer au lieu de sauvegarder, null si on peut.
  String? get refusal => switch (this) {
    absent => null,
    silent =>
      'Ta sauvegarde d\'avant est injoignable : VJOD ne la remplace pas. '
          'Réessaie dans un moment.',
    back =>
      'Ta sauvegarde d\'avant n\'a pas été reprise : rien n\'est remplacé. '
          'Charge-la dans le menu, ou sauvegarde encore une fois pour la '
          'remplacer.',
  };
}

@visibleForTesting
Future<UnreadSave> checkUnreadSave(Future<List<int>?> Function() read) async {
  try {
    final save = await read();
    return save == null || save.isEmpty ? UnreadSave.absent : UnreadSave.back;
  } catch (_) {
    return UnreadSave.silent;
  }
}

/// La sauvegarde rangée quand elle n'a pas pu être reprise au lancement
/// (serveur muet, émulateur qui la refuse) : « elle n'est pas perdue », donc
/// rien ne la remplace sans que le joueur le sache.
class UnreadSaveGuard {
  bool _unread = false;

  /// Lue depuis, sans être reprise. RomM la croit vue ici, et ne la mettrait
  /// plus de côté.
  bool _leftAside = false;

  /// Elle est là, et le joueur le sait : sauvegarder encore la remplace, c'est
  /// son choix.
  bool _announced = false;

  bool get unread => _unread;

  /// À demander dès l'appui sur « Sauvegarder », avant toute attente : un appui
  /// donné avant la phrase ne lui répond pas.
  bool get announced => _announced;

  void unreachable() => _unread = true;

  /// Le jeu l'a refusée au lancement, et part du début.
  void notResumed() => _unread = _leftAside = true;

  /// Demandée depuis, et arrivée trop tard pour être chargée, ou refusée par le
  /// jeu.
  void leftAside() => _leftAside = _unread;

  /// Chargée, remplacée, ou il n'y en a pas : plus rien à protéger.
  void settled() => _unread = _leftAside = _announced = false;

  /// La phrase à montrer tout de suite au lieu de sauvegarder, null si on peut.
  /// [told] : [announced] au moment de l'appui. [keepsOthers] : la source met
  /// d'elle-même de côté une partie jamais lue ici (RomM).
  Future<String?> refusal(
    Future<List<int>?> Function() read, {
    required bool told,
    required bool keepsOthers,
  }) async {
    if (!_unread || told || (keepsOthers && !_leftAside)) return null;
    final before = _leftAside || _announced
        ? UnreadSave.back
        : await checkUnreadSave(read);
    _announced = before == UnreadSave.back;
    return before.refusal;
  }
}

/// La partie en route ([sending]) est arrivée, ou il n'y en avait pas. À
/// demander avant de remplacer celle qu'on a sous les yeux : si l'envoi rate,
/// elle ne vit plus que là. [onSlow] : ça dure, et rien ne bouge à l'écran.
Future<bool> sendingArrived(
  Future<bool>? sending, {
  required VoidCallback onSlow,
}) async {
  if (sending == null) return true;
  final slow = Timer(const Duration(seconds: 1), onSlow);
  try {
    return await sending;
  } catch (_) {
    // Celui qui l'a demandé dit son échec.
    return false;
  } finally {
    slow.cancel();
  }
}

/// The orientations a game screen allows for a [GamePlaybackOrientation].
List<DeviceOrientation> deviceOrientationsFor(GamePlaybackOrientation o) =>
    switch (o) {
      GamePlaybackOrientation.landscape => const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
      GamePlaybackOrientation.portrait => const [DeviceOrientation.portraitUp],
      GamePlaybackOrientation.auto => DeviceOrientation.values,
    };

/// The user's orientation choice. Landscape when preferences aren't wired up,
/// which is how the player widget tests build the screens.
GamePlaybackOrientation currentGamePlaybackOrientation() {
  if (!GetIt.instance.isRegistered<UserPreferences>()) {
    return GamePlaybackOrientation.landscape;
  }
  return GetIt.instance<UserPreferences>().get(
    UserPreferences.gamePlaybackOrientation,
  );
}

Future<void> saveGamePlaybackOrientation(GamePlaybackOrientation o) async {
  if (!GetIt.instance.isRegistered<UserPreferences>()) return;
  await GetIt.instance<UserPreferences>().set(
    UserPreferences.gamePlaybackOrientation,
    o,
  );
}

/// Steps to the next orientation choice, applies it to the device and saves
/// it. Returns the new choice for the caller's state.
GamePlaybackOrientation cycleGamePlaybackOrientation(
  GamePlaybackOrientation current,
) {
  const values = GamePlaybackOrientation.values;
  final next = values[(current.index + 1) % values.length];
  GamePlaybackSystemUi.apply(deviceOrientationsFor(next));
  unawaited(saveGamePlaybackOrientation(next));
  return next;
}

/// Label for an orientation choice. English when no localizations are at hand,
/// as in the native player's context-free menu list.
String gamePlaybackOrientationLabel(
  GamePlaybackOrientation o,
  AppLocalizations? l10n,
) => switch (o) {
  GamePlaybackOrientation.landscape => l10n?.landscape ?? 'Landscape',
  GamePlaybackOrientation.portrait => l10n?.portrait ?? 'Portrait',
  GamePlaybackOrientation.auto => l10n?.auto ?? 'Auto',
};

/// Shared full-screen system UI lifecycle for game players.
///
/// The flags preserve each backend's platform policy: EmulatorJS hides system
/// UI on every host while native playback does so only with touch controls.
/// A null [orientations] leaves the device alone (TV and desktop).
abstract final class GamePlaybackSystemUi {
  static void enter(
    ImmersiveSystemUi screen, {
    required bool immersive,
    List<DeviceOrientation>? orientations,
  }) {
    if (!immersive) return;
    screen.setImmersive(true);
    if (orientations != null) apply(orientations);
  }

  /// Re-applies an orientation choice mid-game, for the in-game menu row.
  static void apply(List<DeviceOrientation> orientations) =>
      SystemChrome.setPreferredOrientations(orientations);

  static Future<void> restore(
    ImmersiveSystemUi screen, {
    required bool immersive,
  }) async {
    if (!immersive) return;
    screen.setImmersive(false);
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }
}
