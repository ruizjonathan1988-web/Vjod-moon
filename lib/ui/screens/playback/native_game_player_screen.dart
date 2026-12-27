import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gamepads/gamepads.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/core_download_service.dart';
import '../../../data/services/games/local_games.dart';
import '../../../data/services/vjod/arena/arena.dart';
import '../../../l10n/app_localizations.dart';
import '../../../data/services/retro_artwork/retro_artwork_activity_gate.dart';
import '../../../playback/arena/arena_broadcast.dart';
import '../../../playback/arena/arena_native.dart';
import '../../../playback/game_archive.dart';
import '../../../playback/game_failure.dart';
import '../../../auth/repositories/user_repository.dart';
import '../../../playback/game_netplay.dart';
import '../../../playback/game_pile_mark.dart';
import '../../../playback/game_speed.dart';
import '../../../playback/game_netplay_relay.dart';
import '../../../playback/local_game_launch.dart';
import '../../../playback/local_game_saves.dart';
import '../../../playback/native_game_player.dart';
import '../../../playback/phone_pad/phone_pad_hub.dart';
import '../../../playback/phone_pad/phone_pad_server.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/game_cores.dart';
import '../../../util/game_library.dart';
import '../../../util/games/game_cleanup.dart';
import '../../../util/games/game_download.dart';
import '../../../util/games/game_exit_notice.dart';
import '../../../util/games/game_keep.dart';
import '../../../util/games/romm.dart' show isRommLibrary, rommOwnerTag;
import '../../../util/games/romm_service.dart';
import '../../../util/touch_gamepad_layout.dart';
import 'touch_gamepad.dart';
import '../settings/emulator_core_settings_screen.dart';
import '../../../util/game_storage.dart';
import '../../../util/core_input_descriptors.dart';
import '../../../util/native_controller_mapping.dart';
import '../../../util/native_controller_player_assignments.dart';
import '../../../util/platform_detection.dart';
import '../../../util/settings_save_retry.dart';
import '../../../util/focus/gamepad/android_gamepad_channel.dart';
import '../../../util/focus/gamepad/gamepad_suppressor.dart';
import '../../../util/system_ui.dart';
import '../../navigation/destinations.dart';
import '../../screensaver/screensaver_controller.dart';
import 'game_playback_ui.dart';
import 'playback_takeover.dart';
import 'native_controller_mapping_screen.dart';
import 'game_audio_owner.dart';
import 'phone_pad_card.dart';

/// Why leaving the controller mapping screen deserves a warning.
enum PlayerOneWarning {
  /// A gamepad is connected, but none of them holds Player 1.
  gamepadNotAssigned,

  /// Player 1's chosen controller is gone and a different gamepad is present.
  assignedControllerMissing,
}

/// Why leaving deserves a warning, or null when it does not.
///
/// The question is not "is Player 1 empty" -- a remote is composed into port 0,
/// so it never is -- but "is a better input going unused". Only a connected
/// gamepad the user could move there earns the interruption. Holding port 0
/// owns Player 1, which covers a keyboard deliberately pinned to it.
@visibleForTesting
PlayerOneWarning? playerOneWarningFor(
  List<NativeControllerDevice> devices, {
  String? pinnedPlayerOneProfileId,
}) {
  if (devices.any((device) => device.port == 0)) return null;
  final hasGamepad = devices.any(
    (device) => device.deviceClass == NativeControllerDeviceClass.gamepad,
  );
  if (!hasGamepad) return null;
  final pinnedIsMissing =
      pinnedPlayerOneProfileId != null &&
      !devices.any((device) => device.id == pinnedPlayerOneProfileId);
  return pinnedIsMissing
      ? PlayerOneWarning.assignedControllerMissing
      : PlayerOneWarning.gamepadNotAssigned;
}

/// The bit [button] drives: its binding, else [fallback] unless something else
/// has claimed that bit.
///
/// Bindings are 1:1, so a default stops firing once another key is bound to the
/// same RetroPad button -- otherwise both would fire it.
@visibleForTesting
int? desktopBitForButton(
  NativeControllerMapping? mapping,
  GamepadButton button,
  int? fallback, {
  String gameId = '',
}) {
  final bound = desktopBoundBit(mapping, button, gameId: gameId);
  if (bound != null) return bound;
  if (fallback == null || mapping == null) return fallback;
  final claimed = mapping
      .bindingsForGame(gameId)
      .values
      .map((b) => 1 << b.retroPadIndex)
      .contains(fallback);
  return claimed ? null : fallback;
}

/// The per-profile binding tables to hand the native side for [gameId].
///
/// The mapping menu resolves through this same call, so what the core plays
/// with and what the menu shows cannot drift. Keycodes only; controller type
/// and stick snap go through their own channels.
@visibleForTesting
String controllerMappingsPayload(
  Map<String, NativeControllerMapping> mappings,
  String gameId,
) => jsonEncode({
  for (final entry in mappings.entries)
    entry.key: {
      for (final binding in entry.value.bindingsForGame(gameId).entries)
        binding.key.toString(): binding.value.retroPadIndex,
    },
});

/// The RetroPad bit a saved binding gives [button], or null when it is unbound.
///
/// Split out so the desktop trigger path is testable: the gamepad stream is a
/// static, and only Windows/Linux read it in Dart.
@visibleForTesting
int? desktopBoundBit(
  NativeControllerMapping? mapping,
  GamepadButton button, {
  String gameId = '',
}) {
  final code = desktopGamepadButtonCodes[button];
  if (mapping == null || code == null) return null;
  final bound = mapping.bindingsForGame(gameId)[code];
  return bound == null ? null : 1 << bound.retroPadIndex;
}

/// The advice lines under a start failure, which all read as one paragraph.
const _errorAdviceStyle = TextStyle(color: Colors.white70, fontSize: 18);

/// Native game player: the libretro core runs in the runner and renders into a
/// Flutter texture, so this screen stays plain Flutter. It downloads and
/// extracts the ROM, plays with a game controller, and syncs the save state on
/// exit. Used on tvOS (bundled cores) and Android/desktop (downloaded cores).
class NativeGamePlayerScreen extends StatefulWidget {
  const NativeGamePlayerScreen({
    super.key,
    required this.libraryId,
    required this.gameId,
    required this.core,
    this.gameName,
    this.startFresh = false,
    this.hardwareRenderingEnabled = true,
    this.netplay,
    this.arena,
    @visibleForTesting this.player,
    @visibleForTesting this.onPhonePads,
  }) : localGame = null;

  /// Plays [localGame], a game file on this device, with no server at all:
  /// the ROM is read in place, its BIOS files are copied into the system
  /// directory, and saves, states, emulator settings and controller mappings
  /// stay on the device (`<saveDir>/local/`). Open it through
  /// `openLocalGame(context, game)` rather than directly.
  NativeGamePlayerScreen.local({
    super.key,
    required LocalGame this.localGame,
    this.startFresh = false,
    this.hardwareRenderingEnabled = true,
    this.netplay,
    @visibleForTesting this.player,
    @visibleForTesting this.onPhonePads,
  }) : libraryId = localGameLibraryId,
       gameId = localGameSaveId(localGame),
       core = localGame.system,
       gameName = localGame.title,
       arena = null;

  /// The device game being played, or null for a server game.
  final LocalGame? localGame;

  final String libraryId;
  final String gameId;
  final String core;
  final String? gameName;
  final bool startFresh;

  /// Whether Android should register its experimental EGL backend.
  final bool hardwareRenderingEnabled;

  /// Jeu en réseau à deux : créer la partie ou rejoindre celle d'un ami.
  /// null pour jouer seul.
  final NetplaySetup? netplay;

  /// VJOD 5.89 : le match de VJOD Arena que l'on joue. La partie part de
  /// zéro et ne touche à la sauvegarde de personne.
  final ArenaMatchRef? arena;

  /// Test-only seam: a fake [NativeGamePlayer] widget tests can drive
  /// through load/event lifecycles without a native runner. Always null in
  /// production, where [NativeGamePlayer.create] picks the platform bridge.
  @visibleForTesting
  final NativeGamePlayer? player;

  /// Test-only seam: hands over the phone pad server once created, so a widget
  /// test can press a phone's buttons without a real phone on the Wi-Fi.
  @visibleForTesting
  final void Function(PhonePadServer server)? onPhonePads;

  @override
  State<NativeGamePlayerScreen> createState() => _NativeGamePlayerScreenState();
}

class _NativeGamePlayerScreenState extends State<NativeGamePlayerScreen>
    with GameAudioOwner, WidgetsBindingObserver, ImmersiveSystemUi {
  // A getter, not a field: a device game must open even where no server
  // client is registered, and it never reads this.
  MediaServerClient get _client => GetIt.instance<MediaServerClient>();

  /// Set once [_prepareLocal] knows the save directory; device games keep
  /// every save through it instead of the server.
  LocalDeviceGamesApi? _localGamesApi;

  bool get _isLocalGame => widget.localGame != null;

  /// Where saves, settings and mappings go: the device for a device game, the
  /// server otherwise.
  GamesApi? get _gamesApi =>
      _isLocalGame ? _localGamesApi : gamesApiForLibrary(widget.libraryId);
  late final NativeGamePlayer _player;
  late final CoreDownloadService _cores = CoreDownloadService(
    GetIt.instance<PreferenceStore>(),
  );

  String get _stateKey {
    final local = widget.localGame;
    return local != null
        ? localGameStateKey(local)
        : gameStateKey(widget.gameId, widget.core);
  }

  /// The stored save state. Server games also migrate off the legacy keys;
  /// device games have only ever had the one key.
  Future<List<int>?> _readSavedState(GamesApi games) => _isLocalGame
      ? games.getSave(_stateKey)
      : loadGameStateWithMigration(games, widget.gameId, widget.core);

  /// La sauvegarde rangée du joueur : lue au lancement, puis la dernière
  /// enregistrée ici. Null s'il n'en a pas.
  Uint8List? _storedSave;

  /// Faux tant que la sauvegarde rangée n'a pas pu être lue : rien ne la
  /// remplace, on ne sait pas ce qu'on effacerait.
  bool _storedSaveKnown = false;

  /// Celle que le lancement n'a pas pu reprendre.
  final _unreadSave = UnreadSaveGuard();

  /// Pourquoi la dernière sauvegarde demandée n'a pas été faite.
  String? _saveRefusal;

  /// La sauvegarde remplacée en dernier est gardée sur cet appareil.
  bool _hasPreviousSave = false;

  /// La sauvegarde du jeu lui-même, que reprendre celle de VJOD remplace.
  GamePileMark? _pileMark;

  /// Elle a changé depuis la dernière sauvegarde VJOD reprise ou enregistrée
  /// ici, ou on ne sait pas : le joueur dit laquelle reprendre.
  GamePileNews _pileNews = GamePileNews.none;

  /// L'émulateur DS range la pile un peu après avoir repris une sauvegarde.
  Timer? _latePileTimer;

  /// Lit la sauvegarde rangée et la retient. Lève une erreur si la source ne
  /// répond pas.
  Future<Uint8List?> _fetchStoredSave(GamesApi games) async {
    final List<int>? save;
    try {
      save = await _readSavedState(games);
    } catch (_) {
      if (!_storedSaveKnown) _unreadSave.unreachable();
      rethrow;
    }
    if (save == null || save.isEmpty) {
      _storedSave = null;
    } else {
      _storedSave = save is Uint8List ? save : Uint8List.fromList(save);
    }
    _storedSaveKnown = true;
    return _storedSave;
  }

  /// Une seule sauvegarde d'avant par jeu et par compte, sur cet appareil :
  /// pareil pour un jeu local, du serveur ou de RomM, sans rien y changer.
  Future<LocalDeviceGamesApi> _previousSaves() async =>
      LocalDeviceGamesApi(p.join((await GameStorage.saveDir()).path, 'avant'));

  String get _previousSaveKey {
    final user = _jellyfinId();
    return user.isEmpty ? _stateKey : '$_stateKey--$user';
  }

  Future<void> _lookForPreviousSave() async {
    try {
      final saves = await _previousSaves();
      _hasPreviousSave = await File(
        localGameSaveFilePath(saves.saveDirPath, _previousSaveKey),
      ).exists();
    } catch (_) {
      _hasPreviousSave = false;
    }
  }

  /// Garde de côté la sauvegarde qui va être remplacée. Au mieux : un appareil
  /// plein n'empêche pas d'enregistrer la nouvelle.
  Future<void> _keepStoredSave() async {
    final previous = _storedSave;
    if (previous == null) return;
    try {
      await (await _previousSaves()).putSave(_previousSaveKey, previous);
      _hasPreviousSave = true;
    } catch (e) {
      debugPrint('[NativeGamePlayerScreen] Previous save not kept: $e');
    }
  }

  /// La copie d'avant prend peut-être la place de la nouvelle sauvegarde, sur un
  /// appareil presque plein. Celle qu'on remplace est toujours là.
  Future<bool> _dropPreviousSave() async {
    try {
      final dropped = await (await _previousSaves()).deleteSave(
        _previousSaveKey,
      );
      _hasPreviousSave = false;
      return dropped;
    } catch (_) {
      return false;
    }
  }

  /// Reprend la partie là où le joueur l'a laissée. Une sauvegarde muette ou
  /// refusée n'empêche pas de jouer, mais il le sait.
  Future<void> _resumeFromSave(GamesApi games) async {
    final Uint8List? save;
    try {
      save = await _fetchStoredSave(games);
    } catch (e) {
      debugPrint(
        '[NativeGamePlayerScreen] Save state unreadable: ${e.runtimeType}',
      );
      // Lue au premier essai, avant « Réessayer ».
      if (_storedSaveKnown) _unreadSave.notResumed();
      _notTaken(unread: true);
      _showTransientMessage(
        'Ta sauvegarde est injoignable pour l\'instant : le jeu part du début. '
        'Elle n\'est pas perdue.',
        duration: const Duration(seconds: 8),
      );
      return;
    }
    // « Réessayer » relance le jeu : seul ce lancement-ci compte.
    _unreadSave.settled();
    // Le joueur a pu partir pendant la lecture : le moteur s'arrête déjà.
    if (save == null || !mounted || _exiting || _error != null) return;
    if (_pileNews != GamePileNews.none) {
      // Il a déjà choisi celle du jeu, et rien n'a été sauvegardé dans VJOD
      // depuis : la question ne revient pas à chaque lancement.
      final answered = await _pileMark?.hasRefused(save) ?? false;
      if (!answered && mounted && !_exiting) {
        _askWhichSave();
      } else {
        _notTaken();
      }
      return;
    }
    final before = await _pileBeforeLoad();
    if (await _player.loadState(save)) {
      _rememberPile(before: before);
    } else {
      _unreadSave.notResumed();
      _showTransientMessage(
        'Ta sauvegarde n\'a pas pu être reprise : le jeu part du début. '
        'Elle n\'est pas perdue.',
        duration: const Duration(seconds: 8),
      );
    }
  }

  /// Le jeu n'a pas pris la sauvegarde rangée. RomM la croyait peut-être vue
  /// ici : la prochaine l'effacerait au lieu de la mettre de côté.
  void _notTaken({bool unread = false}) {
    final games = _gamesApi;
    if (games is RommGamesApi) {
      unawaited(games.notTaken(_stateKey, unread: unread));
    }
  }

  /// La sauvegarde du jeu et celle de VJOD vont ensemble. Elle est sur le
  /// disque : le moteur la range à la pause et après chaque reprise. [before] :
  /// voir [_pileBeforeLoad].
  void _rememberPile({DateTime? before}) {
    final pile = _pileMark;
    if (pile == null) return;
    _latePileTimer?.cancel();
    if (!_writesOwnPile) {
      unawaited(pile.remember());
      return;
    }
    // La pile reprise arrive sur le disque quelques secondes plus tard : ce
    // n'est pas le joueur qui a sauvegardé. Le jeu en pause ne la range pas. S'il
    // part avant, rien n'est retenu : l'ancienne pile est toujours là, et la
    // question avec.
    DateTime? last = before;
    var left = 10;
    _latePileTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (_overlayOpen || _inBackground) return;
      if (left-- <= 0) return timer.cancel();
      final written = await pile.writtenAt();
      if (!timer.isActive || written == null || written == before) return;
      // Peut-être encore en train de s'écrire : au tour suivant.
      if (written != last) {
        last = written;
        return;
      }
      timer.cancel();
      await pile.remember();
    });
  }

  bool get _writesOwnPile {
    final coreId = libretroCoreId(widget.core);
    return coreId != null && writesOwnPile(coreId);
  }

  /// La pile avant une reprise, quand l'émulateur ne la remplace qu'après.
  Future<DateTime?> _pileBeforeLoad() async =>
      _writesOwnPile ? await _pileMark?.writtenAt() : null;

  /// « Celle du jeu », choisie exprès. Retour garde aussi celle du jeu, mais
  /// n'est pas une réponse : la question reviendra.
  void _keepGamePile() {
    final pile = _pileMark;
    final save = _storedSave;
    if (pile != null && save != null) unawaited(pile.refuse(save));
    _closeOverlay();
  }

  /// Rien n'est repris tant que le joueur n'a pas choisi : le jeu est parti
  /// avec sa propre sauvegarde.
  void _askWhichSave() {
    if (widget.netplay?.isHost ?? false) {
      // L'ami attend cette partie : pas de menu en travers.
      _notTaken();
      _showTransientMessage(
        'Ce jeu a sa propre sauvegarde, peut-être plus récente que celle de '
        'VJOD : rien n\'est remplacé. « Charger la sauvegarde », dans le menu, '
        'reprend celle de VJOD.',
        duration: const Duration(seconds: 8),
      );
      return;
    }
    _choosingSave = true;
    // Au lancement, [_launch] ouvre le menu une fois l'image là.
    if (_textureId == null) return;
    if (_overlayOpen) {
      setState(() => _selected = 0);
    } else {
      _toggleOverlay();
    }
  }

  String? _errorText;
  String? get _error => _errorText;

  /// Plus de jeu à l'écran : la manette doit pouvoir choisir « Réessayer ».
  set _error(String? message) {
    _errorText = message;
    _ownPad(message == null);
  }

  /// La manette est au jeu : l'appli ne la lit plus.
  bool _ownsPad = false;

  void _ownPad(bool own) {
    if (own == _ownsPad) return;
    _ownsPad = own;
    if (own) {
      GamepadSuppressor.push();
    } else {
      GamepadSuppressor.pop();
    }
  }

  /// Ce que le moteur dit lui-même de son arrêt, sous la phrase.
  String? _errorDetail;

  /// Le moteur est en cause, pas la connexion : un autre lecteur peut y
  /// arriver.
  bool _engineAtFault = false;

  /// Un lancement est en cours : un autre par-dessus ouvrirait deux jeux.
  bool _preparing = false;
  final FocusNode _retryFocus = FocusNode(debugLabel: 'Réessayer');

  /// Le clavier de l'ordinateur, quand c'est lui qui joue.
  final FocusNode _keyboardFocus = FocusNode(debugLabel: 'Jeu au clavier');

  /// Rien n'a démarré : relancer repart de zéro. Un jeu arrêté en pleine partie
  /// se relance depuis sa fiche, avec sa sauvegarde.
  bool get _canRetry =>
      _error != null && _textureId == null && !_preparing && !_sessionStopped;

  String _status = '';
  double? _progress;
  String? _coreMessage;
  Timer? _coreMessageTimer;

  // Jeu en réseau à deux.
  final GameNetplay _netplay = GameNetplay();
  Timer? _netplayTimer;
  NetplayStatus? _netplayStatus;
  List<String> _netplayInvite = const [];
  // Le message de fin reste affiché quelques secondes, puis disparaît.
  bool _netplayEndShown = false;
  bool _netplayEndHidden = false;
  Timer? _netplayEndTimer;

  /// L'invité joue la partie de l'hôte : sa propre sauvegarde n'est ni
  /// chargée au départ, ni remplacée depuis le menu ou en quittant.
  bool get _isNetplayGuest =>
      widget.netplay != null && !widget.netplay!.isHost;

  /// L'invité est entré chez son ami : ce qui se joue vient de l'hôte, même
  /// une fois celui-ci parti.
  bool _joinedFriend = false;

  /// L'invité joue chez lui : il n'a pas pu entrer, ou il a recommencé le jeu
  /// une fois la partie de son ami finie. Sa sauvegarde est de nouveau à lui.
  bool _guestAlone = false;

  /// La partie en ligne est ouverte : tous les appareils vont au même pas.
  bool get _netplayLive {
    final status = _netplayStatus;
    return status != null && status.phase != NetplayPhase.ended;
  }

  bool get _isArena => widget.arena != null;

  /// La sauvegarde du joueur reste comme elle était.
  bool get _leavesSaveAlone => _isArena || (_isNetplayGuest && !_guestAlone);
  String? _inputNotice;
  Timer? _inputNoticeTimer;
  int? _textureId;
  double _aspect = 4 / 3;
  int _controllers = 1;

  // Same gate controllersChanged pauses on, so resume can't undo that pause.
  bool get _hasNoUsableInput =>
      _controllers == 0 &&
      !usesKeyboardInput &&
      !usesOnScreenControls &&
      _phonePadPorts.isEmpty;

  // The TV in standby or another app in front. A pad that drops or regains its
  // Bluetooth link then must not start the game again behind a dark screen;
  // didChangeAppLifecycleState resumes it once the app is back.
  bool get _inBackground => switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.paused ||
    AppLifecycleState.hidden ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  // Guards the "playing with the remote" notice so it shows once per
  // session rather than every time the remote's Bluetooth link naps and
  // wakes, which would otherwise re-fire controllersChanged repeatedly.
  bool _notifiedNavigationOnly = false;
  bool _exiting = false;

  /// L'écran a rendu la main : la fiche du jeu a déjà demandé ce qu'il y avait
  /// à dire.
  bool _gone = false;
  // Shows the saving indicator and holds the menu while an exit saves.
  bool _savingForExit = false;
  // True once the native session has been told to stop. Separate from
  // _exiting so a fatal error can tear the core down without also
  // suppressing the route pop that the user still needs.
  bool _sessionStopped = false;
  RetroArtworkActivityGate? _artworkActivityGate;
  bool _holdsGameplayArtworkBlock = false;
  ScreensaverController? _screensaverController;
  StreamSubscription<Map<String, dynamic>>? _events;

  // In-game overlay, opened with the Menu button and driven by the same
  // controller (mirrored button events) or the Siri remote (remote presses).
  bool _overlayOpen = false;
  bool _settingsOpen = false;
  bool _controllerMappingOpen = false;
  bool _confirmingExit = false;
  bool _choosingSave = false;

  /// La sauvegarde demandée dans le menu, qui effacerait celle faite dans le
  /// jeu depuis : le joueur confirme d'abord.
  ({List<int> save, bool stored})? _loadToConfirm;
  bool _confirmingControllerMappingExit = false;
  String _controllerMappingExitLeaveLabel = 'Quitter quand même';
  String _controllerMappingExitWarning = '';
  int _selected = 0;
  int _settingsSelected = 0;
  int? _controllerMappingReturnSelection;
  int _fastForward = 1;

  /// Petites box : saut d'images automatique et mesure de la vitesse.
  final GameSpeedChannel _speedChannel = GameSpeedChannel();
  Timer? _speedTimer;
  GameSpeedMeter? _speedMeter;
  bool _speedRecorded = false;
  GamePlaybackOrientation _orientation = currentGamePlaybackOrientation();
  List<GameCoreOption> _options = const [];

  // When set, the overlay shows the value list for this option instead of the
  // settings list, so a choice can be seen and picked rather than cycled blind.
  int? _pickerOption;
  int _pickerSelected = 0;
  bool get _pickerOpen => _pickerOption != null;

  // The overlay lists are driven by an index rather than Flutter focus, so they
  // need to be scrolled to the selection by hand.
  static const double _rowExtent = 58;
  final ScrollController _overlayScroll = ScrollController();
  final ScrollController _settingsScroll = ScrollController();
  final ScrollController _pickerScroll = ScrollController();
  final GlobalKey<NativeControllerMappingScreenState> _controllerMappingKey =
      GlobalKey<NativeControllerMappingScreenState>();
  List<NativeControllerDevice> _controllerDevices = const [];
  Map<String, NativeControllerMapping> _controllerMappings = const {};
  NativeControllerPlayerAssignments _controllerAssignments =
      NativeControllerPlayerAssignments.empty;
  bool _controllerAssignmentsReachable = true;
  Map<int, List<CoreControllerType>> _controllerTypesByPort = const {};
  CoreInputDescriptors _inputDescriptors = CoreInputDescriptors.empty;
  int _controllerRefreshGeneration = 0;
  Future<void> _controllerAssignmentUpdate = Future<void>.value();

  // Controller Start is deferred so it can double as the menu gesture: a quick
  // press reaches the game on release, holding it opens the overlay.
  static const _startHoldDuration = Duration(milliseconds: 1500);
  Timer? _startHoldTimer;
  bool _startHeld = false;
  bool _startHoldConsumed = false;

  // Desktop keyboard: keys map to RetroPad bits and the combined mask is sent
  // to the core.
  int _keyboardMask = 0;
  static final _keyToBit = <LogicalKeyboardKey, int>{
    LogicalKeyboardKey.arrowUp: 1 << 4,
    LogicalKeyboardKey.arrowDown: 1 << 5,
    LogicalKeyboardKey.arrowLeft: 1 << 6,
    LogicalKeyboardKey.arrowRight: 1 << 7,
    LogicalKeyboardKey.keyZ: 1 << 0,
    LogicalKeyboardKey.keyX: 1 << 8,
    LogicalKeyboardKey.keyA: 1 << 1,
    LogicalKeyboardKey.keyS: 1 << 9,
    LogicalKeyboardKey.enter: 1 << 3,
    LogicalKeyboardKey.shiftRight: 1 << 2,
    LogicalKeyboardKey.keyQ: 1 << 10,
    LogicalKeyboardKey.keyW: 1 << 11,
  };

  // Windows and Linux read controllers in Dart through the gamepads package.
  // The other platforms poll them natively in the runner.
  bool get _readsGamepadsInDart =>
      PlatformDetection.isWindows || PlatformDetection.isLinux;
  StreamSubscription<NormalizedGamepadEvent>? _gamepadEvents;
  int _gamepadMask = 0;
  int _stickMask = 0;
  static const _gamepadDeadzone = 0.5;
  static const _gamepadButtonToBit = <GamepadButton, int>{
    GamepadButton.a: 1 << 0,
    GamepadButton.b: 1 << 8,
    GamepadButton.x: 1 << 1,
    GamepadButton.y: 1 << 9,
    GamepadButton.dpadUp: 1 << 4,
    GamepadButton.dpadDown: 1 << 5,
    GamepadButton.dpadLeft: 1 << 6,
    GamepadButton.dpadRight: 1 << 7,
    GamepadButton.leftBumper: 1 << 10,
    GamepadButton.rightBumper: 1 << 11,
    // A pad may report a trigger as a button or as an axis; both resolve
    // through the same binding, and both default to L2/R2.
    GamepadButton.leftTrigger: 1 << 12,
    GamepadButton.rightTrigger: 1 << 13,
    GamepadButton.back: 1 << 2,
    GamepadButton.leftStick: 1 << 14,
    GamepadButton.rightStick: 1 << 15,
  };

  @override
  void initState() {
    super.initState();
    // Without this the emulation thread keeps running after the system Home
    // button. The native side has a pause hook on SurfaceProducer.Callback,
    // but setCallback is a documented no-op for SurfaceTextureSurfaceProducer
    // (see buglog), so that hook never fires and nothing else was listening.
    WidgetsBinding.instance.addObserver(this);
    _player = widget.player ?? NativeGamePlayer.create();
    _acquireGameplayArtworkBlock();
    _acquireScreensaverBlock();
    _enterImmersive();
    // A game owns every key from here; a stale IME binding from the browse
    // screen's search field would otherwise sit in front of the d-pad.
    detachTextInputForPlayback();
    // The pad belongs to the libretro core while a game is running, so UI level
    // pad navigation stays suppressed for the lifetime of this screen, except
    // while an error is all there is to see (see [_error]).
    _ownPad(true);
    claimGameAudio();
    _events = _player.events.listen(
      _onEvent,
      onError: (Object error) {
        _reportFailure('le moteur ne répond plus (${error.runtimeType})');
        _setFatalError(gameStoppedMessage, engineAtFault: true);
      },
    );
    if (_readsGamepadsInDart) {
      _gamepadEvents = Gamepads.normalizedEvents.listen(_onGamepadEvent);
    }
    unawaited(_begin());
  }

  void _acquireGameplayArtworkBlock() {
    if (_holdsGameplayArtworkBlock ||
        !GetIt.instance.isRegistered<RetroArtworkActivityGate>()) {
      return;
    }
    _artworkActivityGate = GetIt.instance<RetroArtworkActivityGate>();
    _holdsGameplayArtworkBlock = true;
    _artworkActivityGate!.setGameplayActive(true);
    // The gate stops new artwork work but frees none of what is already
    // decoded, and the core about to load allocates its own heap and frame
    // buffers on top of whatever this app is still holding.
    releaseImageMemoryForPlayback();
  }

  void _releaseGameplayArtworkBlock() {
    if (!_holdsGameplayArtworkBlock) return;
    _holdsGameplayArtworkBlock = false;
    _artworkActivityGate?.setGameplayActive(false);
  }

  // The screensaver controller owns the wake lock, so marking playback active
  // does both jobs at once: the display stays awake, and the idle screensaver
  // stays disarmed. Taking the wake lock directly leaves the controller
  // believing the app is idle, and the screensaver then draws itself over a
  // running game -- with no way out, because gameplay keys are consumed
  // natively and never reach the dismiss handler in Flutter's key pipeline.
  void _acquireScreensaverBlock() {
    if (!GetIt.instance.isRegistered<ScreensaverController>()) return;
    _screensaverController = GetIt.instance<ScreensaverController>();
    _screensaverController!.setPlaybackActive(true);
  }

  void _releaseScreensaverBlock() {
    final controller = _screensaverController;
    if (controller == null) return;
    _screensaverController = null;
    controller.setPlaybackActive(false);
  }

  @override
  Future<void> pauseForAudioClaim() => _pauseGame();

  /// Le jeu en train d'arriver, pour l'arrêter si on repart avant la fin.
  GameDownload? _romDownload;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _romDownload?.leave();
    // Un match, une partie d'invité ou une sauvegarde ratée laissent leur jeu
    // sur l'appareil : la limite de place se vérifie donc ici aussi.
    unawaited(trimKeptGames());
    _releaseGameplayArtworkBlock();
    _releaseScreensaverBlock();
    releaseGameAudio();
    _events?.cancel();
    _gamepadEvents?.cancel();
    _startHoldTimer?.cancel();
    _latePileTimer?.cancel();
    _coreMessageTimer?.cancel();
    _retryFocus.dispose();
    _keyboardFocus.dispose();
    _netplayTimer?.cancel();
    _netplayEndTimer?.cancel();
    _arenaBroadcast?.stop();
    _arenaApi?.close();
    _phonePadCardTimer?.cancel();
    unawaited(_phonePads?.stop());
    _phonePads = null;
    _speedTimer?.cancel();
    _closeRelay();
    _inputNoticeTimer?.cancel();
    _overlayScroll.dispose();
    _settingsScroll.dispose();
    _pickerScroll.dispose();
    _ownPad(false);
    // Best-effort restore if disposed without going through an exit path.
    unawaited(_restoreSystemUi());
    // _exit() and _backOut() already await/queue their own stop() before
    // popping the route, which is what tears this screen down in the normal
    // case. Calling stop() again here would be a second, redundant teardown
    // of the single per-process libretro session -- and on the native side, a
    // save-state that lands just as a stop() call arrives can hang forever,
    // so every extra unawaited stop() widens that race. Only fire one here
    // when neither exit path already did.
    if (!_sessionStopped) unawaited(_player.stop());
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> event) {
    switch (event['event']) {
      case 'videoGeometry':
        final aspect = (event['aspect'] as num?)?.toDouble();
        if (aspect != null && aspect > 0 && mounted) {
          setState(() => _aspect = aspect);
        }
      case 'controllersChanged':
        final count = (event['count'] as num?)?.toInt() ?? 0;
        // Defaults to false so an older native build that never sends this
        // key behaves exactly as before: no notice, same blocking gate.
        final navigationOnly = event['navigationOnly'] as bool? ?? false;
        if (mounted) setState(() => _controllers = count);
        // The native registry can change independently of the overlay. Refresh
        // profile metadata as a best-effort snapshot; gameplay never waits on
        // this Dart-side work.
        unawaited(_refreshControllerMappings());
        // Keyboard and touch platforms play fine without a controller, so
        // losing the last one should not pause the game there.
        if (!usesKeyboardInput && !usesOnScreenControls) {
          if (_hasNoUsableInput) {
            _pauseGame();
          } else if (!_overlayOpen && !_inBackground) {
            // The overlay owns the visible pause, so a device connecting or
            // waking while it is open must not start the game moving
            // underneath it. Closing the overlay resumes.
            _player.resume();
          }
        }
        // Same platform gate as the pause above: the notice explains why the
        // game is playable with no gamepad, which only needs saying where
        // there is no keyboard or on-screen pad to answer it already. The
        // native side ships to Android phones too, where an attached
        // Bluetooth keyboard would otherwise report navigationOnly.
        if (navigationOnly &&
            !_notifiedNavigationOnly &&
            !usesKeyboardInput &&
            !usesOnScreenControls) {
          _notifiedNavigationOnly = true;
          _showInputNotice(
            'Aucune manette connectée : tu joues avec la télécommande.',
          );
        }
      case 'menuPressed':
        _toggleOverlay();
      case 'remotePress':
        _onRemotePress(event['key']?.toString());
      case 'button':
        final index = (event['index'] as num?)?.toInt() ?? -1;
        final pressed = event['pressed'] as bool? ?? false;
        if (index == 3 &&
            !PlatformDetection.isAppleTV &&
            !_controllerMappingOpen) {
          _onStartButton(pressed);
        } else if (_overlayOpen) {
          // The mapping screen is unmounted while confirming; fall through to _nav.
          if (_mappingTakesButtons) {
            // Both edges: Controller Test needs the release to cancel its
            // exit hold. handleButton drops the releases it does not want.
            _controllerMappingKey.currentState?.handleButton(index, pressed);
          } else if (pressed) {
            _nav(_navForButton(index));
          }
        }
      case 'coreMessage':
        _showCoreMessage(event['message']?.toString());
      case 'error':
        _onEngineStopped(event['message']?.toString());
    }
  }

  void _onEngineStopped(String? message) {
    final detail = gameStopDetail(message);
    // Le moteur peut nommer le fichier du jeu, qui n'a rien à faire ailleurs.
    final said = detail == null || _isLocalGame
        ? ''
        : ' : ${withoutPrivateNames(detail)}';
    _reportFailure('le moteur s\'est arrêté$said');
    _setFatalError(gameStoppedMessage, detail: detail, engineAtFault: true);
  }

  /// Personne ne peut réparer ça depuis son canapé : Ma TV le garde pour Jon.
  void _reportFailure(String what) {
    if (!mounted || _exiting) return;
    reportGameFailure(
      what,
      system: widget.core,
      engine: libretroCoreId(widget.core) ?? '',
      title: _isLocalGame ? '' : widget.gameName ?? '',
    );
  }

  // Shared by the in-band 'error' event and the event stream's own onError:
  // an unrecoverable native failure. When a texture is already live, this
  // stops the core and drops it so the error message isn't shown floating
  // over a frozen game. Guarded against _sessionStopped so it never races the
  // stop() that the normal exit path already performs.
  void _setFatalError(
    String message, {
    String? detail,
    bool engineAtFault = false,
  }) {
    if (!mounted) return;
    _releaseGameplayArtworkBlock();
    final hadTexture = _textureId != null && !_sessionStopped;
    setState(() {
      _error = message;
      _errorDetail = detail;
      _engineAtFault = engineAtFault;
      if (hadTexture) {
        _textureId = null;
        // Le menu cacherait l'erreur, et ses boutons n'ont plus de jeu.
        _leaveOverlay();
      } else if (_choosingSave) {
        // Mort avant d'avoir pu poser la question.
        _choosingSave = false;
        _notTaken();
      }
    });
    if (hadTexture) {
      // L'ami, lui, ne doit pas attendre un moteur arrêté.
      _netplayTimer?.cancel();
      _closeRelay();
      // Mark the session as torn down so dispose()'s stop() guard and any
      // later _exit()/_backOut() do not stop() a second time. The route pop
      // stays available: _exiting is deliberately left alone here, so the
      // user is never stranded on the error screen behind a dead back button.
      _sessionStopped = true;
      unawaited(_player.stop());
    }
  }

  void _showTransientMessage(
    String message, {
    Duration duration = const Duration(seconds: 3),
    bool now = false,
  }) {
    if (!mounted) return;
    showGamePlaybackMessage(context, message, duration: duration, now: now);
  }

  // Cores warn about things like missing system files while they run, so show
  // the latest one briefly over the game rather than dropping it.
  void _showCoreMessage(String? message) {
    if (message == null || message.isEmpty || !mounted) return;
    setState(() => _coreMessage = message);
    _timeCoreMessage();
  }

  /// Six secondes à l'écran : celles passées hors de l'appli ne comptent pas,
  /// personne n'y lit « la sauvegarde n'a pas pu être enregistrée ».
  void _timeCoreMessage() {
    _coreMessageTimer?.cancel();
    if (_coreMessage == null || _inBackground) return;
    _coreMessageTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && !_inBackground) setState(() => _coreMessage = null);
    });
  }

  // Kept separate from _coreMessage: the core emits its own messages at
  // session start and would otherwise clobber this notice.
  void _showInputNotice(String? message) {
    if (message == null || message.isEmpty || !mounted) return;
    _inputNoticeTimer?.cancel();
    setState(() => _inputNotice = message);
    // Shorter than a core message's six seconds: this one says the same thing
    // every launch, so it only has to register, not be read.
    _inputNoticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _inputNotice = null);
    });
  }

  // Mirrored RetroPad indices: 0=confirm (bottom face), 8=cancel (east face),
  // 4=up, 5=down, 6=left, 7=right.
  String? _navForButton(int index) => const {
    4: 'up',
    5: 'down',
    6: 'left',
    7: 'right',
    0: 'confirm',
    8: 'cancel',
  }[index];

  // Controller Start: a quick press is pulsed to the game on release, holding
  // past the threshold opens the overlay, and while the overlay is open a press
  // just closes it. tvOS keeps its native Start injection and menu button, so
  // this tracker never runs there.
  void _onStartButton(bool pressed) {
    if (pressed) {
      if (_overlayOpen) {
        _startHoldConsumed = true;
        _toggleOverlay();
        return;
      }
      _startHoldConsumed = false;
      _startHoldTimer?.cancel();
      _startHoldTimer = Timer(_startHoldDuration, () {
        _startHoldTimer = null;
        _startHoldConsumed = true;
        if (mounted) {
          setState(() => _startHeld = false);
          _toggleOverlay();
        }
      });
      if (mounted) setState(() => _startHeld = true);
    } else {
      _startHoldTimer?.cancel();
      _startHoldTimer = null;
      final consumed = _startHoldConsumed;
      _startHoldConsumed = false;
      if (mounted && _startHeld) setState(() => _startHeld = false);
      if (!consumed) _player.pulseButton(3);
    }
  }

  void _sendMask() {
    _player.setInput(
      0,
      _keyboardMask |
          _touchMask |
          _gamepadMask |
          _stickMask |
          (_phonePadMasks[0] ?? 0),
    );
  }

  // « Tout le monde joue » : des téléphones servent de manettes. La box sert
  // elle-même la page manette sur le Wi-Fi (voir playback/phone_pad/).
  PhonePadServer? _phonePads;
  String? _phonePadLink;
  String? _phonePadError;
  bool _phonePadCardVisible = false;
  Timer? _phonePadCardTimer;
  List<int> _phonePadPorts = const [];
  bool _phonePadVisited = false;
  // Boutons envoyés au jeu, par place ; et boutons bruts du téléphone, pour
  // piloter le menu pause.
  final Map<int, int> _phonePadMasks = {};
  final Map<int, int> _phonePadRaw = {};

  // Places déjà tenues : la manette tactile de l'écran et les vraies
  // manettes. La télécommande n'a pas de place à elle.
  Set<int> _phonePadBusyPorts() => {
    if (usesOnScreenControls) 0,
    for (final device in _controllerDevices)
      if (device.deviceClass == NativeControllerDeviceClass.gamepad &&
          device.port != null)
        device.port!,
  };

  Future<void> _startPhonePads() async {
    if (_phonePads != null) {
      setState(() => _phonePadCardVisible = true);
      _closeOverlay();
      return;
    }
    final server = PhonePadServer(
      busyPorts: _phonePadBusyPorts,
      onState: _onPhonePadState,
      onMenu: (_) {
        if (mounted) _toggleOverlay();
      },
      onSeatsChanged: _onPhonePadSeats,
      onVisit: () {
        if (mounted && !_phonePadVisited) {
          setState(() => _phonePadVisited = true);
        }
      },
    );
    _phonePads = server;
    widget.onPhonePads?.call(server);
    setState(() {
      _phonePadCardVisible = true;
      _phonePadLink = null;
      _phonePadError = null;
    });
    final ok = await server.start();
    final host = ok ? await PhonePadServer.lanAddress() : null;
    if (!mounted || _phonePads != server) {
      await server.stop();
      return;
    }
    setState(() {
      if (!ok) {
        _phonePadError = 'Impossible d\'ouvrir la manette sur cet appareil.';
      } else if (host == null) {
        _phonePadError =
            'Pas de Wi-Fi trouvé : connecte cet appareil au réseau de la maison.';
      } else {
        _phonePadLink = server.link(host).toString();
      }
    });
  }

  Future<void> _stopPhonePads() async {
    final server = _phonePads;
    _phonePads = null;
    _phonePadCardTimer?.cancel();
    if (mounted) {
      setState(() {
        _phonePadCardVisible = false;
        _phonePadLink = null;
        _phonePadError = null;
        _phonePadPorts = const [];
      });
    }
    unawaited(AndroidGamepadChannel.setReservedPorts(const []));
    await server?.stop();
  }

  void _togglePhonePadCard() {
    _phonePadCardTimer?.cancel();
    setState(() => _phonePadCardVisible = !_phonePadCardVisible);
  }

  void _onPhonePadSeats(List<int> ports) {
    if (!mounted) return;
    final joined = ports.length > _phonePadPorts.length;
    setState(() => _phonePadPorts = ports);
    // Une manette allumée après coup prendra une autre place.
    unawaited(AndroidGamepadChannel.setReservedPorts(ports));
    if (joined) {
      // Sur une box, rien d'autre ne demande au moteur quelles places lisent un
      // vrai joystick : celui du téléphone ne ferait que la croix.
      unawaited(_refreshAnalogPorts());
      // La carte reste le temps que les autres scannent, puis s'efface.
      _phonePadCardTimer?.cancel();
      _phonePadCardTimer = Timer(const Duration(seconds: 20), () {
        if (mounted) setState(() => _phonePadCardVisible = false);
      });
      // Le jeu attendait une manette : un téléphone suffit.
      if (_controllers == 0 &&
          !_overlayOpen &&
          !_inBackground &&
          !usesKeyboardInput &&
          !usesOnScreenControls) {
        _player.resume();
      }
    }
  }

  /// L'écran des touches cache le menu : les boutons sont pour lui, sinon ils
  /// feraient bouger et valideraient le menu qu'on ne voit plus. Sa question de
  /// sortie, elle, se répond comme le menu.
  bool get _mappingTakesButtons =>
      _controllerMappingOpen && !_confirmingControllerMappingExit;

  void _onPhonePadState(int port, PhonePadState state) {
    if (!mounted) return;
    final previous = _phonePadRaw[port] ?? 0;
    _phonePadRaw[port] = state.mask;
    if (_overlayOpen) {
      // Jeu en pause : le téléphone pilote le menu, rien ne part au jeu.
      if (_mappingTakesButtons) {
        // Dans les deux sens : l'essai de la manette attend le relâchement.
        for (final index in const [4, 5, 6, 7, 0, 8]) {
          final bit = 1 << index;
          final pressed = state.mask & bit != 0;
          if (pressed == (previous & bit != 0)) continue;
          _controllerMappingKey.currentState?.handleButton(index, pressed);
        }
      } else {
        for (final action in phonePadMenuActions(previous, state.mask)) {
          _nav(action);
        }
      }
      _applyPhonePad(port, const PhonePadState(0));
      return;
    }
    _applyPhonePad(port, state);
  }

  void _applyPhonePad(int port, PhonePadState state) {
    final analog = _analogPorts & (1 << port) != 0;
    final input = phonePadEngineInput(state, analog: analog);
    final before = _phonePadMasks[port] ?? 0;
    _phonePadMasks[port] = input.mask;
    if (port == 0) {
      if (before != input.mask) _sendMask();
    } else if (before != input.mask) {
      unawaited(_player.setInput(port, input.mask));
    }
    if (analog) {
      unawaited(_player.setPadState(port, input.lx, input.ly, 0, 0));
    }
  }

  void _onGamepadEvent(NormalizedGamepadEvent event) {
    final button = event.button;
    if (button != null) {
      final pressed = event.value != 0;
      if (button == GamepadButton.start && !_controllerMappingOpen) {
        _onStartButton(pressed);
        return;
      }
      if (_overlayOpen) {
        // The game is paused under the overlay, so drop any held buttons and
        // drive the menu instead.
        if (_gamepadMask != 0 || _stickMask != 0) {
          _gamepadMask = 0;
          _stickMask = 0;
          _sendMask();
        }
        // The remapping panel is driven by RetroPad indices from the native
        // 'button' event stream, which only Android and the Apple runners
        // emit -- desktop runners consume setInput and send nothing back. So
        // the panel has to be fed from here, or its rows would sit inert
        // while the d-pad quietly moved the pause menu underneath it.
        //
        // No guard against the press that is being captured for a binding:
        // handleButton already ignores everything while _capturing is set,
        // which is what keeps the button the user is binding from also
        // activating the row they are binding it to.
        // Same gate as the 'button' handler above.
        if (_mappingTakesButtons) {
          // Both edges, for the same reason as the native route.
          final index = _retroPadIndexForGamepad(button);
          if (index != null) {
            _controllerMappingKey.currentState?.handleButton(index, pressed);
          }
        } else if (pressed) {
          _nav(_navActionForGamepad(button));
        }
        return;
      }
      final bit = _bitForGamepadButton(event.gamepadId, button);
      if (bit == null) return;
      _gamepadMask = pressed ? _gamepadMask | bit : _gamepadMask & ~bit;
      _sendMask();
      return;
    }
    final axis = event.axis;
    if (axis == null || _overlayOpen) return;
    switch (axis) {
      case GamepadAxis.leftStickX:
        _setStickBits(1 << 6, 1 << 7, event.value);
      case GamepadAxis.leftStickY:
        _setStickBits(1 << 5, 1 << 4, event.value);
      case GamepadAxis.leftTrigger:
        _setTriggerBit(
          event.gamepadId,
          GamepadButton.leftTrigger,
          1 << 12,
          event.value,
        );
      case GamepadAxis.rightTrigger:
        _setTriggerBit(
          event.gamepadId,
          GamepadButton.rightTrigger,
          1 << 13,
          event.value,
        );
      default:
        return;
    }
    _sendMask();
  }

  /// The RetroPad bit a physical button should set, honouring any custom
  /// mapping saved for the controller that produced it.
  ///
  /// A button the user has not rebound keeps [_gamepadButtonToBit]'s default,
  /// unless something else is now bound to that RetroPad button: bindings are
  /// 1:1, so bind Y to RetroPad A and the physical A stops sending A. Matches
  /// Android's table and EmulatorJS, which clears duplicates the same way.
  int? _bitForGamepadButton(String gamepadId, GamepadButton button) {
    final mapping = _controllerMappings[desktopControllerDeviceId(gamepadId)];
    return desktopBitForButton(
      mapping,
      button,
      _gamepadButtonToBit[button],
      gameId: widget.gameId,
    );
  }

  // Negative stick values map to the first bit, positive to the second. The Y
  // axis reports up as positive, so up is the positive bit there.
  void _setStickBits(int negativeBit, int positiveBit, double value) {
    _stickMask &= ~(negativeBit | positiveBit);
    if (value <= -_gamepadDeadzone) {
      _stickMask |= negativeBit;
    } else if (value >= _gamepadDeadzone) {
      _stickMask |= positiveBit;
    }
  }

  /// Sets whichever RetroPad bit an analog trigger is bound to.
  ///
  /// Triggers arrive as axes here but are BOUND as buttons, so a pad reporting
  /// a trigger either way honours the one binding. The bit last driven is
  /// remembered so rebinding a held trigger releases the bit it used to drive
  /// instead of stranding it.
  void _setTriggerBit(
    String gamepadId,
    GamepadButton trigger,
    int fallbackBit,
    double value,
  ) {
    final mapping = _controllerMappings[desktopControllerDeviceId(gamepadId)];
    final bit =
        desktopBoundBit(mapping, trigger, gameId: widget.gameId) ?? fallbackBit;
    // Keyed by pad too: two controllers resolve the same trigger to different
    // bits, and a shared key let one clear the bit the other was holding.
    final key = (gamepadId, trigger);
    final previous = _triggerBits[key];
    if (previous != null && previous != bit) _stickMask &= ~previous;
    _triggerBits[key] = bit;
    _stickMask = value >= _gamepadDeadzone
        ? _stickMask | bit
        : _stickMask & ~bit;
  }

  /// The bit each pad's analog trigger currently drives; see [_setTriggerBit].
  final Map<(String, GamepadButton), int> _triggerBits =
      <(String, GamepadButton), int>{};

  /// The RetroPad index [NativeControllerMappingScreen.handleButton] expects
  /// for a physical button. Deliberately the raw button rather than the
  /// remapped one: the panel is navigated with the pad as it physically is,
  /// otherwise a half-finished remap could leave the user unable to reach the
  /// row that would fix it.
  int? _retroPadIndexForGamepad(GamepadButton button) => switch (button) {
    GamepadButton.dpadUp => 4,
    GamepadButton.dpadDown => 5,
    GamepadButton.dpadLeft => 6,
    GamepadButton.dpadRight => 7,
    GamepadButton.a => 0,
    GamepadButton.b => 8,
    _ => null,
  };

  String? _navActionForGamepad(GamepadButton button) => switch (button) {
    GamepadButton.dpadUp => 'up',
    GamepadButton.dpadDown => 'down',
    GamepadButton.dpadLeft => 'left',
    GamepadButton.dpadRight => 'right',
    GamepadButton.a => 'confirm',
    GamepadButton.b => 'cancel',
    _ => null,
  };

  void _onRemotePress(String? key) => _nav(key == 'select' ? 'confirm' : key);

  // On-screen touch gamepad. The pad widget owns the gesture state and hands
  // over the merged bits and stick vectors, and the screen only forwards them.
  int _touchMask = 0;
  // Ports the core reads a stick on. A touch stick elsewhere snaps to the d-pad.
  int _analogPorts = 0;
  // The pad's own libretro controller type on port 0 (PlayStation DualShock).
  int _touchPadType = retroDeviceJoypad;

  void _onTouchMask(int mask) {
    _touchMask = mask;
    _sendMask();
  }

  void _onTouchSticks(Offset left, Offset right) {
    int ax(double v) => (v * 32767).round().clamp(-32767, 32767);
    unawaited(
      _player.setPadState(
        0,
        ax(left.dx),
        ax(left.dy),
        ax(right.dx),
        ax(right.dy),
      ),
    );
  }

  void _onTouchPointer(bool pressed, double x, double y) => unawaited(
    _player.setPointer(0, pressed, (x * 32767).round(), (y * 32767).round()),
  );

  Future<void> _refreshAnalogPorts() async {
    final ports = await _player.analogStickPorts();
    if (mounted && ports != _analogPorts) {
      setState(() => _analogPorts = ports);
    }
  }

  // The pad's own controller type applies only while no physical controller
  // holds port 0, since a connected pad's saved type wins there.
  Future<void> _applyTouchPadType(String coreId) async {
    final type = GetIt.instance.isRegistered<UserPreferences>()
        ? GetIt.instance<UserPreferences>().touchPadControllerType(coreId) ??
              retroDeviceJoypad
        : retroDeviceJoypad;
    if (type == retroDeviceJoypad && _touchPadType == retroDeviceJoypad) {
      return;
    }
    if (_controllerDevices.any((d) => d.port == 0)) return;
    try {
      await _player.setControllerType(0, type);
      _touchPadType = type;
    } catch (_) {
      _touchPadType = retroDeviceJoypad;
    }
    unawaited(_refreshInputDescriptors());
    await _refreshAnalogPorts();
  }

  bool get _hasTouchPadType =>
      usesOnScreenControls && libretroCoreId(widget.core) == 'pcsx_rearmed';

  Future<void> _cycleTouchPadType() async {
    final coreId = libretroCoreId(widget.core);
    if (coreId == null) return;
    final next = _touchPadType == pcsxDualShockDeviceType
        ? retroDeviceJoypad
        : pcsxDualShockDeviceType;
    if (GetIt.instance.isRegistered<UserPreferences>()) {
      await GetIt.instance<UserPreferences>().setTouchPadControllerType(
        coreId,
        next,
      );
    }
    if (_controllerDevices.any((d) => d.port == 0)) {
      _showTransientMessage(
        'Enregistré. Une manette connectée occupe le port 1 : son type ne change pas.',
      );
      return;
    }
    try {
      await _player.setControllerType(0, next);
    } catch (_) {
      _showTransientMessage('Ce type de manette n\'est pas pris en charge par cet émulateur.');
      return;
    }
    if (!mounted) return;
    setState(() => _touchPadType = next);
    unawaited(_refreshInputDescriptors());
    unawaited(_refreshAnalogPorts());
  }

  // Desktop keyboard: Escape or Backspace opens the overlay, arrows and Enter
  // drive it while open, and everything else feeds the RetroPad mask to the
  // core.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Plus de jeu : le clavier sert aux boutons de l'écran d'erreur.
    if (_error != null) return KeyEventResult.ignored;
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.backspace)) {
      _toggleOverlay();
      return KeyEventResult.handled;
    }
    if (_overlayOpen && event is KeyDownEvent) {
      if (_mappingTakesButtons) {
        final index = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowUp => 4,
          LogicalKeyboardKey.arrowDown => 5,
          LogicalKeyboardKey.arrowLeft => 6,
          LogicalKeyboardKey.arrowRight => 7,
          LogicalKeyboardKey.enter || LogicalKeyboardKey.space => 0,
          _ => null,
        };
        if (index == null) return KeyEventResult.ignored;
        _controllerMappingKey.currentState?.handleButton(index, true);
        return KeyEventResult.handled;
      }
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowUp:
          _moveSelection(-1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowDown:
          _moveSelection(1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowLeft:
          _changeValue(-1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowRight:
          _changeValue(1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.enter:
        case LogicalKeyboardKey.space:
          _confirm();
          return KeyEventResult.handled;
      }
    }
    // Only the platforms that actually play with a keyboard turn keys into
    // RetroPad bits. Android reads controllers natively and forwards them over
    // the gamepad channel, so mapping them here as well would send every press
    // to the core twice.
    if (!usesKeyboardInput) return KeyEventResult.ignored;
    final bit = _keyToBit[event.logicalKey];
    if (bit == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _keyboardMask |= bit;
    } else if (event is KeyUpEvent) {
      _keyboardMask &= ~bit;
    } else {
      return KeyEventResult.ignored;
    }
    _sendMask();
    return KeyEventResult.handled;
  }

  // Menu opens or closes the overlay. The rest only act while it is open.
  void _nav(String? action) {
    switch (action) {
      case 'menu':
        _toggleOverlay();
      case 'up':
        if (_overlayOpen) _moveSelection(-1);
      case 'down':
        if (_overlayOpen) _moveSelection(1);
      case 'left':
        if (_overlayOpen) _changeValue(-1);
      case 'right':
        if (_overlayOpen) _changeValue(1);
      case 'confirm':
        if (_overlayOpen) _confirm();
      case 'cancel':
        if (_overlayOpen) _overlayBack();
    }
  }

  // Steps back one overlay level: the value picker returns to the settings
  // list, the settings list to the pause menu, and the pause menu resumes.
  void _overlayBack() {
    if (_savingForExit) return;
    // Back out of the confirmation before any other level, so a stray Back
    // never falls through to something that ends the session.
    if (_confirmingExit) {
      _cancelExitConfirmation();
    } else if (_confirmingControllerMappingExit) {
      _cancelControllerMappingExitConfirmation();
    } else if (_pickerOpen) {
      setState(() => _pickerOption = null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _settingsOpen) {
          centerGamePlaybackMenuSelection(
            _settingsScroll,
            _settingsSelected,
            rowExtent: _rowExtent,
          );
        }
      });
    } else if (_settingsOpen) {
      setState(() => _settingsOpen = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _overlayOpen) {
          centerGamePlaybackMenuSelection(
            _overlayScroll,
            _selected,
            rowExtent: _rowExtent,
          );
        }
      });
    } else if (_controllerMappingOpen) {
      // The mapping screen has its own levels (armed capture, player and
      // controller-type pickers, copy confirmation). Let it step back through
      // them first; closing outright would skip the list the user came from.
      if (_controllerMappingKey.currentState?.handleBack() == true) return;
      unawaited(_requestControllerMappingClose());
    } else {
      _closeOverlay();
    }
  }

  Future<void> _begin() async {
    _preparing = true;
    try {
      await _prepare();
    } finally {
      _preparing = false;
      if (mounted && _error != null) {
        setState(() {});
        _focusRetry();
      }
    }
  }

  /// À la télécommande, « Réessayer » est déjà choisi.
  void _focusRetry() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _canRetry) _retryFocus.requestFocus();
  });

  Future<void> _prepare() async {
    final local = widget.localGame;
    if (local != null) return _prepareLocal(local);
    // Every failure path releases the block, so a retry has to take it again.
    _acquireGameplayArtworkBlock();
    final games = _gamesApi;
    if (games == null) {
      _releaseGameplayArtworkBlock();
      setState(() => _error = 'Ce serveur ne gère pas les jeux.');
      return;
    }
    final coreId = libretroCoreId(widget.core);
    if (coreId == null || !nativeCanPlay(widget.core)) {
      _releaseGameplayArtworkBlock();
      setState(() => _error = 'Cette console n\'est pas encore prise en charge.');
      return;
    }
    try {
      // Isolated from the outer try below: this reads persisted, user-editable
      // JSON, and a corrupt mapping must degrade to default controller
      // mappings rather than turn a cosmetic remap problem into a hard
      // "Could not start this game" failure for the whole screen.
      try {
        await _loadControllerMappings(games);
      } catch (e) {
        debugPrint(
          '[NativeGamePlayerScreen] Ignoring bad controller mapping data: $e',
        );
        _controllerDevices = const [];
        _controllerMappings = const {};
      }

      // tvOS and macOS bundle their cores, so the native side loads them from
      // the app. Android, Windows, and Linux load a downloaded file.
      String? corePath;
      if (!bundlesGameCores) {
        if (!supportsCoreDownloads) {
          _releaseGameplayArtworkBlock();
          if (mounted) {
            setState(
              () => _error = 'Cette console n\'est pas prise en charge sur cet appareil.',
            );
          }
          return;
        }
        corePath = await installedCorePath(coreId);
        // Un fichier sans la marque « installé » est une installation coupée.
        if (corePath == null || !_cores.isInstalled(coreId)) {
          // Petites box : le cœur se télécharge au premier jeu, comme pour
          // les jeux de l'appareil.
          corePath = await _downloadCoreForLocalGame(coreId);
          if (corePath == null) return;
        }
      }

      final detail = await games.getGame(widget.libraryId, widget.gameId);
      if (detail == null || !mounted) {
        _releaseGameplayArtworkBlock();
        if (mounted) setState(() => _error = 'Jeu introuvable.');
        return;
      }

      await GameStorage.migrateOffCache();
      if (!await _installSupportFiles(coreId)) return;
      final systemDir = await GameStorage.systemDir();
      var saveDir = await GameStorage.saveDir();
      if (_isArena) {
        // Un match a sa propre pile de cartouche : pas celle du joueur.
        saveDir = Directory(p.join(saveDir.path, 'arena'));
        await saveDir.create(recursive: true);
      }
      final cacheDir = await GameStorage.romDir(
        widget.libraryId,
        widget.gameId,
      );
      await GameStorage.writeMeta(cacheDir, detail.title, detail.systemLabel);
      // Five awaited IO calls happened since the last mounted check above, and
      // only one native libretro session can exist per process -- so backing
      // out mid-extraction must not let a later step start a session on a
      // torn-down screen.
      if (!mounted) return;

      setState(() {
        _status = 'Téléchargement…';
        _progress = null;
      });
      // The server names these files; a traversal or absolute path here means
      // the server is hostile or compromised. Reject rather than sanitize
      // (same decision as the native host's lh_load game_id guard) and
      // surface it as a visible error instead of silently writing wherever
      // the name points.
      final String romFileName;
      try {
        romFileName = sanitizeDownloadFileName(detail.fileName);
      } on FormatException catch (e) {
        _setFatalError(
          'Le nom du fichier de ce jeu n\'est pas valide : impossible de le télécharger. (${e.message})',
        );
        return;
      }
      final romFile = File(p.join(cacheDir.path, romFileName));
      // VJOD : une archive déjà extraite a laissé son marqueur et son .zip a
      // été effacé pour libérer la place : rien à télécharger.
      final extracted = isArcadeFamilyCore(widget.core)
          ? null
          : await reusableGameExtraction(cacheDir);
      if (!mounted) return;
      if (extracted == null) {
        final download = _romDownload = GameDownload.start(
          games,
          libraryId: widget.libraryId,
          gameId: widget.gameId,
          file: romFile,
          expectedBytes: detail.sizeBytes,
          keepsArchive: isArcadeFamilyCore(widget.core),
          onProgress: (received, total) {
            if (mounted && total > 0) {
              setState(() => _progress = received / total);
            }
          },
        );
        try {
          await download.done;
        } on GameDownloadCancelled {
          return; // L'écran est parti : dispose() a tout rendu.
        } on GameDownloadException catch (e) {
          _setFatalError(e.message);
          return;
        } finally {
          _romDownload = null;
        }
      }
      unawaited(markGameUsed(cacheDir));

      for (final bios in detail.bios) {
        final String biosFileName;
        try {
          biosFileName = sanitizeDownloadFileName(bios.fileName);
        } on FormatException catch (e) {
          _setFatalError(
            'Le nom d\'un fichier BIOS nécessaire n\'est pas valide : impossible de le télécharger. (${e.message})',
          );
          return;
        }
        await fetchGameBios(
          games,
          libraryId: widget.libraryId,
          bios: bios,
          file: File(p.join(systemDir.path, biosFileName)),
        );
      }
      if (!mounted) return;

      setState(() {
        _status = 'Démarrage…';
        _progress = null;
      });
      final contentPath =
          extracted ??
          await _extractIfArchive(
            romFile,
            cacheDir,
            preserveArchive: isArcadeFamilyCore(widget.core),
            // Le .zip est dans le cache du jeu : effacé une fois extrait.
            removeArchive: true,
          );
      if (contentPath == null) {
        _releaseGameplayArtworkBlock();
        // Extraction may already have reported something more specific than this.
        if (mounted && _error == null) {
          setState(() => _error = 'Ce format d\'archive n\'est pas pris en charge.');
        }
        return;
      }

      await _launch(
        games: games,
        coreId: coreId,
        corePath: corePath,
        contentPath: contentPath,
        systemDir: systemDir.path,
        saveDir: saveDir.path,
      );
    } catch (e) {
      _releaseGameplayArtworkBlock();
      // load() may have succeeded before this threw, leaving the host, audio
      // thread and texture allocated behind the error screen. stop() is
      // idempotent, so calling it when nothing loaded is safe.
      await _player.stop();
      _showStartFailure(e);
    }
  }

  /// The part of a launch shared by server and device games, once the core,
  /// the content and the folders are ready: emulator settings, the native
  /// session, controller types, then the saved state. Throws on failure; the
  /// caller's catch shows the error.
  Future<void> _launch({
    required GamesApi games,
    required String coreId,
    required String? corePath,
    required String contentPath,
    required String systemDir,
    required String saveDir,
  }) async {
    Map<String, String>? settingsJson;
    try {
      settingsJson = await _loadSettings(games, coreId);
      _coreOptionsReadable = true;
    } catch (_) {
      // Unreachable is not the same as absent. Starting on defaults is
      // recoverable; persisting those defaults over settings we never
      // managed to read is not, so writes stay disabled for this session.
      _coreOptionsReadable = false;
    }
    // Avant qu'il soit imposé : il dit où la Dreamcast rangeait ses cartes.
    final cardOption = settingsJson?[dreamcastCardOption];
    // Preserve stored values while filling missing options with app defaults.
    settingsJson = withCoreOptionDefaults(coreId, settingsJson);
    // Avant que le moteur n'y touche : il la réécrit pendant le jeu.
    final place = await GamePilePlace.prepare(
      saveDir: saveDir,
      gameId: widget.gameId,
      // Un jeu de l'appareil a une seule sauvegarde VJOD pour tous, et un match
      // une pile à part.
      owner: _isLocalGame || _isArena ? '' : rommOwnerTag(_jellyfinId()),
      coreId: coreId,
      contentPath: contentPath,
      systemDir: systemDir,
      cardOption: cardOption,
      fresh: _isArena,
    );
    _pileMark = place.mark;
    _pileNews = await place.mark.news();
    // Last check before starting the one-per-process native session: if the
    // screen was unmounted while settings were loading, starting it now
    // would leave a session running with nothing left to tear it down.
    if (!mounted || _exiting) return;
    final info = await _player.load(
      core: coreId,
      corePath: corePath,
      romPath: contentPath,
      systemDir: systemDir,
      saveDir: place.saveDir,
      gameId: place.saveId,
      options: settingsJson,
      hardwareRenderingEnabled: widget.hardwareRenderingEnabled,
    );
    // Retour fait disparaître l'écran un instant plus tard : le jeu arrêté
    // entre-temps ne doit pas repartir derrière la fiche.
    if (!mounted || _exiting) {
      await _player.stop();
      return;
    }
    _aspect = info.aspect > 0 ? info.aspect : 4 / 3;
    _controllers = await _player.controllerCount();
    _notifiedNavigationOnly = false;
    await _loadControllerTypes(coreId, games);
    if (usesOnScreenControls) {
      await _applyTouchPadType(coreId);
      await _refreshAnalogPorts();
      // The host only knows a port is analog once the core has read a
      // stick, a couple of frames in, so ask again once the game is running.
      Timer(const Duration(seconds: 1), () {
        if (mounted) unawaited(_refreshAnalogPorts());
      });
    }

    await _player.start();
    unawaited(_startSpeedMeter());
    if (!_leavesSaveAlone) {
      unawaited(_lookForPreviousSave());
      if (!widget.startFresh) await _resumeFromSave(games);
    }
    if (await _stoppedAlready()) return;
    // Après la sauvegarde : c'est cette partie-là que l'hôte envoie à son ami.
    final netplay = widget.netplay;
    if (netplay != null) await _beginNetplay(netplay);
    if (await _stoppedAlready()) return;
    if (mounted) setState(() => _textureId = info.textureId);
    if (mounted) _startArenaBroadcast();
    // The app may have left the screen while the game was loading.
    if (mounted && _inBackground) unawaited(_pauseGame());
    if (mounted && _choosingSave && !_exiting) _toggleOverlay();
  }

  /// Le moteur s'est arrêté dès ses premières images (l'erreur est à l'écran),
  /// ou la personne est repartie : pas d'image à montrer.
  Future<bool> _stoppedAlready() async {
    if (_error == null && !_exiting) return false;
    _netplayTimer?.cancel();
    _closeRelay();
    await _player.stop();
    return true;
  }

  /// Petites box : saute des images quand l'appareil prend du retard, et
  /// mesure si la console tourne bien ici (verdict gardé sur l'appareil).
  Future<void> _startSpeedMeter() async {
    GameDeviceTier tier;
    try {
      tier = currentGameDeviceTier;
    } catch (_) {
      tier = GameDeviceTier.normal;
    }
    await _speedChannel.setAutoFrameskip(autoFrameskipFor(tier));
    final meter = GameSpeedMeter(read: _speedChannel.read);
    _speedMeter = meter;
    _speedTimer?.cancel();
    _speedTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!mounted || _speedRecorded) return;
      await meter.tick(active: _speedActive);
      final verdict = meter.verdict;
      if (verdict != null && !_speedRecorded) {
        _speedRecorded = true;
        _speedTimer?.cancel();
        await GameSpeeds.record(widget.core, verdict);
      }
    });
    await meter.tick(active: _speedActive);
  }

  /// Met le jeu en pause ; la mesure de vitesse ne compte pas ce moment.
  Future<void> _pauseGame() {
    _speedMeter?.interrupt();
    return _player.pause();
  }

  /// Vrai jeu : ni pause, ni menu, ni avance rapide, ni partie à deux.
  bool get _speedActive =>
      mounted &&
      _textureId != null &&
      !_exiting &&
      !_overlayOpen &&
      !_hasNoUsableInput &&
      _fastForward == 1 &&
      widget.netplay == null &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// VJOD 5.57 : la partie à deux par Ma TV (pont local vers la seedbox).
  /// L'invité a un pont ; l'hôte, un salon par invité (jusqu'à trois).
  NetplayRelayBridge? _relayBridge;
  NetplayRelayHost? _relayHost;
  String? _relayCode;

  /// Les ports de cet appareil déjà annoncés au moteur réseau.
  int _netplayLocalMask = 1;

  String _jellyfinName() {
    try {
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<UserRepository>()) return '';
      return getIt<UserRepository>().currentUser?.name ?? '';
    } catch (_) {
      return '';
    }
  }

  String _jellyfinId() {
    try {
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<UserRepository>()) return '';
      return getIt<UserRepository>().currentUser?.id ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Par Ma TV : ouvre ou rejoint la partie, puis rend le réglage à donner
  /// au moteur. Null si Ma TV ne répond pas.
  Future<NetplaySetup?> _relaySetup(NetplaySetup setup) async {
    final api = NetplayRelayApi();
    final server = api.server;
    if (server == null) return null;
    if (setup.isHost) {
      final room = await api.create(
        title: widget.gameName ?? '',
        system: widget.core,
        // Un jeu de l'appareil n'a pas d'écran à rouvrir chez l'ami : il
        // rejoint avec le code, depuis le même jeu chez lui.
        route: _isLocalGame
            ? ''
            : Destinations.gamePlayerOf(
                widget.libraryId,
                widget.gameId,
                core: widget.core,
                name: widget.gameName,
              ),
        who: _jellyfinName(),
      );
      if (room == null) return null;
      // Le premier salon est déjà créé ; les suivants, à l'arrivée de
      // chaque ami.
      NetplayRoom? first = room;
      final relayHost = NetplayRelayHost(
        openRoom: () async {
          final ready = first;
          if (ready != null) {
            first = null;
            return ready;
          }
          return api.create(
            title: room.title.isNotEmpty ? room.title : widget.gameName ?? '',
            system: widget.core,
            route: room.route,
            who: room.who,
          );
        },
        openBridge: (code, {required onFriend, required onClosed}) =>
            NetplayRelayBridge.host(
              server,
              code,
              enginePort: setup.port,
              onFriend: onFriend,
              onClosed: onClosed,
            ),
        onCode: (code) {
          _shareArenaCode(code);
          // Null en fermant : [_closeRelay] a déjà vidé [_relayHost], et l'écran
          // est peut-être en train de partir.
          if (mounted && _relayHost != null) setState(() => _relayCode = code);
        },
      );
      if (!await relayHost.start()) {
        await relayHost.close();
        return null;
      }
      _relayHost = relayHost;
      _relayCode = relayHost.code;
      return setup;
    }
    final bridge = await NetplayRelayBridge.join(server, setup.code!);
    if (bridge == null) return null;
    _relayBridge = bridge;
    return setup.localJoin(bridge.localPort);
  }

  /// La partie en ligne est finie, ou n'a pas pu s'ouvrir : le moteur n'écoute
  /// plus. Sans ça, un salon resterait ouvert chez Ma TV, avec un code qui ne
  /// mène nulle part.
  void _closeRelay() {
    final host = _relayHost;
    final bridge = _relayBridge;
    _relayHost = null;
    _relayBridge = null;
    _relayCode = null;
    unawaited(host?.close());
    unawaited(bridge?.close());
  }

  // VJOD Arena : les images du match pour la chaîne Arena.
  ArenaBroadcast? _arenaBroadcast;
  ArenaApi? _arenaApi;

  /// Seul l'appareil qui a lancé le match envoie ses images ; en ligne, c'est
  /// l'hôte.
  void _startArenaBroadcast() {
    final ref = widget.arena;
    if (ref == null || _isNetplayGuest || !ArenaNative.supported) return;
    const native = ArenaNative();
    final api = _arenaApi ??= ArenaApi();
    // Petite box, ou partie en ligne : moins d'images, le jeu d'abord.
    var gentle = widget.netplay != null;
    try {
      gentle = gentle || currentGameDeviceTier == GameDeviceTier.light;
    } catch (_) {}
    _arenaBroadcast = ArenaBroadcast(
      capture: () => native.frame(width: 320, aspect: _aspect),
      send: (jpeg) => api.sendFrame(ref, jpeg),
      active: () => mounted && !_exiting && !_overlayOpen && !_inBackground,
      watched: Duration(milliseconds: gentle ? 300 : 130),
    )..start();
  }

  /// Match en ligne : le code à rejoindre s'affiche tout seul chez
  /// l'adversaire, dans le tableau du tournoi.
  void _shareArenaCode(String? code) {
    final ref = widget.arena;
    if (ref == null) return;
    // Un client à part : ce mot part aussi quand l'écran se ferme.
    final api = ArenaApi();
    final turn = ++_arenaCodeTurn;
    unawaited(
      api
          .shareRoom(
            _jellyfinName(),
            ref,
            code ?? '',
            wanted: () => turn == _arenaCodeTurn,
          )
          .then((said) {
            if (said.isNotEmpty) _showTransientMessage(said);
          })
          .whenComplete(api.close),
    );
  }

  /// Le dernier code compte : un envoi qui insiste ne remet pas l'ancien.
  int _arenaCodeTurn = 0;

  Future<void> _beginNetplay(NetplaySetup setup) async {
    if (setup.viaMaTv) {
      final relayed = await _relaySetup(setup);
      if (!mounted) {
        // Écran quitté pendant l'ouverture : [dispose] est déjà passé.
        _closeRelay();
        return;
      }
      if (relayed == null) {
        _showTransientMessage(
          setup.isHost
              ? 'Ma TV ne répond pas : impossible d\'ouvrir la partie à deux, tu joues seul.'
              : 'Impossible de rejoindre : code faux, partie finie, ou Ma TV ne '
                    'répond pas. Tu joues seul.',
          duration: const Duration(seconds: 6),
        );
        await _playOwnGame();
        return;
      }
      setup = relayed;
    }
    if (setup.isHost && _relayCode == null) {
      final invite = await netplayInviteAddresses();
      _netplayInvite = [for (final a in invite) a.address];
    }
    final ok = await _netplay.begin(setup);
    if (!mounted) return;
    if (!ok) {
      _closeRelay();
      _showTransientMessage(
        setup.isHost
            ? 'Impossible d\'ouvrir la partie à deux : tu joues seul.'
            : 'Adresse de ton ami illisible : tu joues seul.',
      );
      await _playOwnGame();
      return;
    }
    await _pollNetplay();
    // Partie refusée d'entrée, ou écran déjà fermé : plus rien à relever.
    if (!mounted || _netplayEndShown) return;
    _netplayTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_pollNetplay()),
    );
  }

  /// L'invité n'est jamais entré chez son ami : il joue seul, avec sa partie à
  /// lui, comme s'il avait simplement ouvert le jeu.
  Future<void> _playOwnGame() async {
    final games = _gamesApi;
    if (!_isNetplayGuest || _isArena || _guestAlone || games == null) return;
    _guestAlone = true;
    _menuRowsChanged();
    unawaited(_lookForPreviousSave());
    if (!widget.startFresh) await _resumeFromSave(games);
  }

  /// Recommencer relit la pile du joueur : une fois la partie de l'ami finie,
  /// c'est de nouveau son jeu à lui.
  void _ownGameAfterRestart() {
    if (!_isNetplayGuest || _netplayLive || _guestAlone || !mounted) return;
    setState(() => _guestAlone = true);
    unawaited(_lookForPreviousSave());
  }

  /// Des lignes du menu, peut-être ouvert, viennent d'apparaître ou de partir :
  /// la sélection revient sur la première, qui ne fait jamais de dégât.
  void _menuRowsChanged() {
    if (!mounted) return;
    setState(() => _selected = 0);
    ensureGamePlaybackMenuSelectionVisible(
      _overlayScroll,
      0,
      rowExtent: _rowExtent,
    );
  }

  /// Les ports de cet appareil qui jouent en réseau : le port 0, plus ceux
  /// des manettes branchées et des téléphones-manettes (une place chacun
  /// dans la partie).
  int _netplayLocalPorts() => netplayLocalPortsMask([
    for (final d in _controllerDevices)
      if (d.deviceClass == NativeControllerDeviceClass.gamepad &&
          d.port != null)
        d.port!,
    ..._phonePadPorts,
  ]);

  Future<void> _pollNetplay() async {
    final mask = _netplayLocalPorts();
    if (mask != _netplayLocalMask) {
      _netplayLocalMask = mask;
      await _netplay.setLocalPorts(mask);
    }
    final status = await _netplay.status();
    if (!mounted || status == null) return;
    if (_isNetplayGuest &&
        (status.phase == NetplayPhase.playing ||
            status.frame > 0 ||
            status.myPorts != 0)) {
      _joinedFriend = true;
    }
    setState(() => _netplayStatus = status);
    if (status.phase != NetplayPhase.ended || _netplayEndShown) return;
    _netplayEndShown = true;
    _netplayTimer?.cancel();
    _netplayEndTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _netplayEndHidden = true);
    });
    _closeRelay();
    _menuRowsChanged();
    if (!_joinedFriend) await _playOwnGame();
  }

  Widget _buildNetplayBadge(Rect pictureRect) {
    final status = _netplayStatus!;
    final label = netplayLabel(
      status,
      invite: _netplayInvite,
      roomCode: _relayCode,
      viaMaTv: _relayHost != null,
      slowLink: (_relayBridge?.slow ?? false) || (_relayHost?.slow ?? false),
    );
    final alert = status.phase != NetplayPhase.playing || status.stalled;
    return Positioned(
      left: 16,
      right: 16,
      top: pictureRect.top + 8,
      child: IgnorePointer(
        child: SafeArea(
          bottom: false,
          child: Align(
            alignment: alert ? Alignment.topCenter : Alignment.topLeft,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: alert ? 16 : 10,
                vertical: alert ? 10 : 4,
              ),
              decoration: BoxDecoration(
                color: alert ? Colors.black87 : Colors.black45,
                borderRadius: BorderRadius.circular(alert ? 10 : 6),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: alert ? Colors.white : Colors.white70,
                  fontSize: alert ? 16 : 12,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [_prepare] for a game file on this device: no server call at all. The
  /// core comes from the game's system, the ROM is read where it is (a .zip
  /// is unpacked into the cache like a downloaded one), the BIOS files next to
  /// the games are copied into the system directory, and every save goes to
  /// the device through [LocalDeviceGamesApi].
  Future<void> _prepareLocal(LocalGame game) async {
    // Every failure path releases the block, so a retry has to take it again.
    _acquireGameplayArtworkBlock();
    void fail(String message) {
      _releaseGameplayArtworkBlock();
      if (mounted) setState(() => _error = message);
    }

    final choice = chooseLocalGameCore(
      game.system,
      platform: currentLocalCorePlatform(),
    );
    final coreId = choice.coreId;
    if (coreId == null) {
      fail(choice.error ?? 'Ce jeu ne peut pas être lancé sur cet appareil.');
      return;
    }
    try {
      final saveRoot = await GameStorage.saveDir();
      final games = _localGamesApi ??= LocalDeviceGamesApi(saveRoot.path);
      // Same isolation as the server path: a corrupt mapping file must not
      // stop the game from starting.
      try {
        await _loadControllerMappings(games);
      } catch (e) {
        debugPrint(
          '[NativeGamePlayerScreen] Ignoring bad controller mapping data: $e',
        );
        _controllerDevices = const [];
        _controllerMappings = const {};
      }

      final gameFile = File(game.path);
      if (!await gameFile.exists()) {
        fail(
          'Le fichier de ce jeu est introuvable (${game.path}). Vérifie que '
          'la carte SD ou le dossier de tes jeux est toujours là, puis '
          'relance la recherche des jeux.',
        );
        return;
      }

      // tvOS and macOS bundle their cores. Android, Windows and Linux load a
      // downloaded file, fetched here the first time it is needed.
      String? corePath;
      if (!bundlesGameCores) {
        corePath = await installedCorePath(coreId);
        if (corePath == null || !_cores.isInstalled(coreId)) {
          corePath = await _downloadCoreForLocalGame(coreId);
          if (corePath == null) return;
        }
      }

      await GameStorage.migrateOffCache();
      if (!await _installSupportFiles(coreId)) return;
      final systemDir = await GameStorage.systemDir();
      final saveDir = Directory(localGameSaveDirPath(saveRoot.path));
      await saveDir.create(recursive: true);
      if (!mounted) return;
      setState(() {
        _status = 'Préparation du jeu…';
        _progress = null;
      });

      await _copyLocalBios(game, systemDir);
      // What the core will see: the system directory after the copy. A BIOS
      // next to the games that could not be copied does not count.
      final missing = localMissingBiosMessage(
        game.system,
        game.path,
        await _fileNamesIn(systemDir),
      );
      if (missing != null) {
        fail(missing);
        return;
      }

      final cacheDir = await GameStorage.romDir(localGameLibraryId, game.id);
      await GameStorage.writeMeta(cacheDir, game.title, game.system);
      await _forgetStaleExtraction(cacheDir, gameFile);
      if (!mounted) return;
      setState(() => _status = 'Démarrage…');
      final contentPath = await _extractIfArchive(
        gameFile,
        cacheDir,
        preserveArchive: isArcadeFamilyCore(game.system),
      );
      if (contentPath == null) {
        // Extraction may already have reported something more specific.
        if (_error == null) {
          fail(
            "Ce format d'archive n'est pas pris en charge (seul le .zip "
            "l'est). Décompresse le jeu dans son dossier puis relance la "
            'recherche des jeux.',
          );
        } else {
          _releaseGameplayArtworkBlock();
        }
        return;
      }

      await _launch(
        games: games,
        coreId: coreId,
        corePath: corePath,
        contentPath: contentPath,
        systemDir: systemDir.path,
        saveDir: saveDir.path,
      );
    } catch (e) {
      _releaseGameplayArtworkBlock();
      // Same teardown as the server path: load() may have succeeded first.
      await _player.stop();
      _showStartFailure(e);
    }
  }

  /// Downloads the core a device game needs, with the same service as the
  /// emulator cores settings screen. Returns its path, or null once an error
  /// is on screen.
  Future<String?> _downloadCoreForLocalGame(String coreId) async {
    if (!supportsCoreDownloads || !_cores.isAvailable(coreId)) {
      _releaseGameplayArtworkBlock();
      if (mounted) {
        setState(
          () => _error =
              "L'émulateur de cette console n'existe pas pour cet appareil.",
        );
      }
      return null;
    }
    if (!mounted) return null;
    setState(() {
      _status = "Téléchargement de l'émulateur…";
      _progress = 0;
    });
    try {
      await _cores.download(
        coreId,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
    } catch (e) {
      debugPrint('[NativeGamePlayerScreen] Core download failed: $e');
      _reportFailure('moteur pas téléchargé (${gameFailureSummary(e)})');
      _releaseGameplayArtworkBlock();
      if (mounted) {
        setState(
          () => _error =
              "L'émulateur de cette console n'a pas pu être téléchargé. "
              'Vérifie la connexion internet et réessaie.',
        );
      }
      return null;
    }
    if (mounted) setState(() => _progress = null);
    final path = await installedCorePath(coreId);
    if (path == null) {
      _releaseGameplayArtworkBlock();
      if (mounted) {
        setState(
          () => _error =
              "L'émulateur de cette console n'a pas pu être installé.",
        );
      }
    }
    return mounted ? path : null;
  }

  /// Copies a device game's BIOS files into the system directory under the
  /// names its core looks for. A file already there with the same size is
  /// left alone; a failed copy is only logged, since the missing-BIOS check
  /// that follows reports what actually matters.
  Future<void> _copyLocalBios(LocalGame game, Directory systemDir) async {
    for (final copy in localBiosCopyPlan(game)) {
      try {
        final source = File(copy.source);
        if (!await source.exists()) continue;
        final target = File(p.join(systemDir.path, copy.target));
        if (await target.exists() &&
            await target.length() == await source.length()) {
          continue;
        }
        await target.parent.create(recursive: true);
        await source.copy(target.path);
      } catch (e) {
        debugPrint('[NativeGamePlayerScreen] Could not copy a BIOS: $e');
      }
    }
  }

  static Future<List<String>> _fileNamesIn(Directory dir) async {
    final names = <String>[];
    try {
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File) names.add(p.basename(entry.path));
      }
    } on FileSystemException {
      // Whatever was listed is all that can be relied on.
    }
    return names;
  }

  /// A device game's file can change under the same path (a new dump in place
  /// of the old one). The ROM unpacked from its .zip is then out of date, so
  /// the marker that points at it is dropped and the zip is unpacked again.
  static Future<void> _forgetStaleExtraction(
    Directory cacheDir,
    File gameFile,
  ) async {
    final marker = File(p.join(cacheDir.path, '.extracted'));
    try {
      if (!await marker.exists()) return;
      final extractedAt = await marker.lastModified();
      final changedAt = await gameFile.lastModified();
      if (changedAt.isAfter(extractedAt)) await marker.delete();
    } on FileSystemException {
      // Worst case the previous extraction is reused.
    }
  }

  /// Makes sure the core's support files are in the system directory, fetching
  /// them if they are missing. PSP is the case that matters, since the core
  /// boots straight into a failure without them. Returns false once the error
  /// is on screen.
  Future<bool> _installSupportFiles(String coreId) async {
    if (await coreSupportFilesInstalled(coreId)) return true;
    if (!mounted) return false;
    setState(() {
      _status = 'Installation des fichiers système…';
      _progress = 0;
    });
    try {
      await _cores.installSupportFiles(
        coreId,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
    } catch (e) {
      _reportFailure('fichiers système pas installés (${gameFailureSummary(e)})');
      if (mounted) {
        setState(
          () => _error =
              'Impossible d\'installer les fichiers système de cet émulateur. Vérifie ta connexion et réessaie.',
        );
      }
      return false;
    }
    if (mounted) setState(() => _progress = null);
    return mounted;
  }

  /// Whether the detail page of this game offers the other player: server
  /// games only, RomM and device games have just this one.
  ///
  /// The advice that sends the user there follows `load_failed`, which is
  /// deliberately not reported as an error condition the user should try to
  /// interpret. It is the single code every native load failure
  /// collapses into -- the core rejecting the ROM, and the core demanding a
  /// renderer this host does not provide, arrive here identically -- so naming
  /// a cause would be a guess. What every one of those cases has in common is
  /// that the same game is very likely playable through the other backend, so
  /// the message points at the control that switches it. The wording matches
  /// the game detail screen's own labels so the user is looking for a string
  /// that actually appears on screen.
  ///
  /// The most common trigger today is a hardware-rendered core: the host
  /// answers RETRO_ENVIRONMENT_SET_HW_RENDER with false, and cores with no
  /// software renderer (e.g. Nintendo 64's mupen64plus_next) fail their
  /// content load outright.
  bool get _hasOtherPlayer =>
      emulatorJsAvailable && !_isLocalGame && !isRommLibrary(widget.libraryId);

  /// The core whose settings the error screen offers, if any.
  String? get _settingsCoreId => libretroCoreId(widget.core);

  /// Null until checked, then whether this core has settings we can actually
  /// show. Only some runners implement the probe, so offering the button
  /// everywhere would promise a fix the platform cannot deliver.
  bool? _coreOptionsAvailable;

  Future<void> _checkCoreOptionsAvailable() async {
    var available = false;
    try {
      final coreId = _settingsCoreId;
      final corePath =
          coreId == null ? null : await installedCorePath(coreId);
      if (corePath != null) {
        final systemDir = await GameStorage.systemDir();
        final probed = await _player.probeOptions(corePath, systemDir.path);
        available = probed.isNotEmpty;
      }
    } catch (_) {
      // Treated the same as "no settings": the button must not appear.
    }
    // « Réessayer » a pu être pressé avant la réponse.
    if (mounted && _error != null) {
      setState(() => _coreOptionsAvailable = available);
      _focusRetry();
    }
  }

  Future<void> _openCoreSettings() async {
    final coreId = _settingsCoreId;
    if (coreId == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmulatorCoreSettingsScreen(
          coreId: coreId,
          system: widget.core,
          // Ceux du jeu passent devant ceux de la console : c'est eux qu'il
          // faut remettre par défaut.
          games: _gamesApi,
          saveId: _gameOptionsSaveId(coreId),
        ),
      ),
    );
  }

  /// Clears the error and loads again: the connection may be back, or a
  /// changed setting may take effect.
  Future<void> _retry() async {
    if (!mounted || _exiting || !_canRetry) return;
    // Ce que l'essai raté a laissé d'une partie en ligne : sans ça, l'invité
    // passerait pour quelqu'un qui joue seul, avec sa propre sauvegarde.
    _netplayTimer?.cancel();
    _netplayEndTimer?.cancel();
    _closeRelay();
    _speedTimer?.cancel();
    setState(() {
      _netplayStatus = null;
      _netplayEndShown = false;
      _netplayEndHidden = false;
      _joinedFriend = false;
      _guestAlone = false;
      _choosingSave = false;
      _error = null;
      _errorDetail = null;
      _engineAtFault = false;
      _coreOptionsAvailable = null;
      _status = '';
      _progress = null;
    });
    // Le bouton s'en va : sans ça, le clavier ne jouerait plus.
    if (usesKeyboardInput) _keyboardFocus.requestFocus();
    await _begin();
  }

  /// Un lancement raté : la phrase à l'écran, le détail à Ma TV.
  void _showStartFailure(Object error) {
    if (!mounted || _exiting) return;
    final message = gameFailureMessage(error);
    // Un appareil plein n'est pas une panne, et la personne sait quoi faire.
    if (message != deviceFullMessage) {
      _reportFailure('ne se lance pas (${gameFailureSummary(error)})');
    }
    final code = GameLoadError.of(error);
    setState(() {
      _error = message;
      _engineAtFault = code != GameLoadError.unknown;
    });
    if (code == GameLoadError.loadFailed) {
      unawaited(_checkCoreOptionsAvailable());
    }
  }

  /// Returns the playable content path: the file itself, the launch file of
  /// a .zip extracted next to it (see [extractGameArchive]), or (when
  /// [preserveArchive] is true) the zip path unmodified. Arcade cores
  /// (FBNeo/MAME) identify a machine by the zip's own name and expect every
  /// chip inside it, so they get the archive itself.
  /// 7z is not readable here yet.
  ///
  /// The file's signature decides, not its name: a server unpacks a single-ROM
  /// archive itself and sends the raw ROM under the archive's own name, so a
  /// download called .zip is often a plain ROM already.
  Future<String?> _extractIfArchive(
    File file,
    Directory cacheDir, {
    bool preserveArchive = false,
    bool removeArchive = false,
  }) async {
    if (preserveArchive) return file.path;

    final signature = await _readSignature(file);
    if (_is7zSignature(signature)) return null;
    if (!_isZipSignature(signature)) return file.path;

    // VJOD : toute l'archive est extraite (jeux en plusieurs fichiers, CD
    // en .cue + .bin, plusieurs disques) et le bon fichier est choisi, dans
    // un isolat : l'écran de chargement reste vivant. Un fichier de
    // l'appareil (lu en place) n'est jamais effacé.
    try {
      return await extractGameArchive(
        file,
        cacheDir,
        removeArchive: removeArchive,
      );
    } on GameArchiveException catch (e) {
      _reportFailure('archive illisible');
      _setFatalError(e.message);
      return null;
    }
  }

  static Future<List<int>> _readSignature(File file) async {
    final handle = await file.open();
    try {
      return await handle.read(6);
    } finally {
      await handle.close();
    }
  }

  static bool _isZipSignature(List<int> s) =>
      s.length >= 4 &&
      s[0] == 0x50 &&
      s[1] == 0x4B &&
      s[2] == 0x03 &&
      s[3] == 0x04;

  static bool _is7zSignature(List<int> s) =>
      s.length >= 6 &&
      s[0] == 0x37 &&
      s[1] == 0x7A &&
      s[2] == 0xBC &&
      s[3] == 0xAF &&
      s[4] == 0x27 &&
      s[5] == 0x1C;

  /// This game's emulator settings for this device, falling back through the
  /// documents written before each narrowing of scope: per game, then the
  /// core-wide one.
  ///
  /// Older documents are inherited in memory but never written back to. The
  /// core-wide one holds every game's options for this core, so copying it
  /// forward would carry another game's dipswitches along. The first write
  /// stores this game's options under the current id, which is the migration.
  Future<Map<String, String>?> _loadSettings(
    GamesApi games,
    String coreId,
  ) async {
    final own = await _readSettings(games, _gameOptionsSaveId(coreId));
    if (own != null) return own;
    final perGame = await _readSettings(
      games,
      _legacyGameOptionsSaveId(coreId),
    );
    if (perGame != null) return perGame;
    return _readSettings(games, _legacyCoreOptionsSaveId(coreId));
  }

  Future<Map<String, String>?> _readSettings(
    GamesApi games,
    String saveId,
  ) async {
    final blob = await games.getSave(saveId, kind: 'settings');
    if (blob == null || blob.isEmpty) return null;
    final text = String.fromCharCodes(blob);
    final map = <String, String>{};
    for (final line in text.split('\n')) {
      final eq = line.indexOf('=');
      if (eq > 0) {
        map[line.substring(0, eq)] = line.substring(eq + 1);
      }
    }
    return map.isEmpty ? null : map;
  }

  // Exit is the one destructive action in this menu, and it is reachable by a
  // single press from several input paths. Confirming it as a replacement
  // action list rather than a dialog keeps it navigable by remote, gamepad and
  // keyboard alike, because selection, wrapping and scrolling are all driven
  // off this list. "Keep playing" is first so the default highlight is the
  // safe choice.
  List<_OverlayAction> _actions() {
    if (_confirmingExit) {
      return [
        _OverlayAction('Continuer à jouer', _closeOverlay),
        if (!_leavesSaveAlone)
          _OverlayAction('Sauvegarder et quitter', _saveAndExit),
        _OverlayAction(
          _leavesSaveAlone ? 'Quitter le jeu' : 'Quitter sans sauvegarder',
          () => unawaited(_exit(discard: true)),
          danger: true,
        ),
      ];
    }
    if (_confirmingControllerMappingExit) {
      return [
        _OverlayAction(
          'Continuer les réglages',
          _cancelControllerMappingExitConfirmation,
        ),
        _OverlayAction(
          _controllerMappingExitLeaveLabel,
          _closeControllerMapping,
          danger: true,
        ),
      ];
    }
    // La première est sans risque : celle de VJOD reste rangée.
    if (_choosingSave) {
      return [
        _OverlayAction('Celle du jeu', _keepGamePile),
        _OverlayAction(
          'Celle de VJOD',
          () {
            setState(() => _choosingSave = false);
            // Jusqu'à ce qu'elle soit reprise : refusée, elle ne serait pas
            // remplacée sans que le joueur le sache.
            _unreadSave.notResumed();
            unawaited(
              _loadFrom(() async => _storedSave, stored: true, confirmed: true),
            );
          },
        ),
      ];
    }
    final toConfirm = _loadToConfirm;
    if (toConfirm != null) {
      return [
        _OverlayAction('Garder ma partie', _closeOverlay),
        _OverlayAction('Charger quand même', () {
          setState(() => _loadToConfirm = null);
          unawaited(
            _loadFrom(
              () async => toConfirm.save,
              stored: toConfirm.stored,
              confirmed: true,
            ),
          );
        }, danger: true),
      ];
    }
    return _mainActions();
  }

  List<_OverlayAction> _mainActions() => [
    _OverlayAction('Reprendre', _closeOverlay),
    _OverlayAction('Appuyer sur Start', () => _pressButton(3)),
    _OverlayAction('Appuyer sur Select', () => _pressButton(2)),
    // Un match d'Arena ou la partie d'un ami : la sauvegarde du joueur n'a
    // rien à y faire, ni dans un sens ni dans l'autre.
    if (!_leavesSaveAlone) ...[
      _OverlayAction('Sauvegarder la partie', _saveState),
      _OverlayAction('Charger la sauvegarde', _loadState),
      if (_hasPreviousSave)
        _OverlayAction('Charger la sauvegarde d\'avant', _loadPreviousSave),
    ],
    if (!_isArena && !_netplayLive)
      _OverlayAction(
        _fastForward > 1 ? 'Avance rapide : activée' : 'Avance rapide : désactivée',
        _toggleFastForward,
      ),
    // Chez l'invité, recommencer seul ne ferait que le décaler de l'hôte.
    if (!(_isNetplayGuest && _netplayLive))
      _OverlayAction('Recommencer', _restart),
    // Hidden when nothing was found to remap, which covers both the Apple
    // platforms (no remapping at all) and a desktop session with no controller
    // plugged in, where the panel would open onto an empty list.
    if (_controllerDevices.isNotEmpty)
      _OverlayAction('Touches de la manette', _openControllerMapping),
    _OverlayAction('Réglages de l\'émulateur', _openSettings),
    _OverlayAction('Réinitialiser les réglages de l\'émulateur', _resetEmulatorSettings),
    // Phone-only rows go last so the rows above keep their index on every
    // platform.
    if (usesOnScreenControls)
      _OverlayAction(
        'Orientation: ${gamePlaybackOrientationLabel(_orientation, null)}',
        _cycleOrientation,
      ),
    if (_hasTouchPadType)
      _OverlayAction(
        'Manette tactile : '
        '${_touchPadType == pcsxDualShockDeviceType ? 'DualShock' : 'Standard'}',
        _cycleTouchPadType,
      ),
    if (!kIsWeb && _phonePads == null)
      _OverlayAction('Manettes téléphones', () => unawaited(_startPhonePads())),
    if (_phonePads != null) ...[
      _OverlayAction(
        _phonePadCardVisible
            ? 'Manettes téléphones : cacher le QR code'
            : 'Manettes téléphones : afficher le QR code',
        _togglePhonePadCard,
      ),
      _OverlayAction(
        'Arrêter les manettes téléphones',
        () => unawaited(_stopPhonePads()),
      ),
    ],
    _OverlayAction('Quitter', _requestExit),
  ];

  /// Asks before ending a running session.
  ///
  /// Only while a game is actually running: on the loading or error screen
  /// there is nothing to lose, and making the user confirm their way off a
  /// failure message would be obstructive.
  void _requestExit() {
    if (_textureId == null || _error != null) {
      _exit();
      return;
    }
    setState(() {
      _confirmingExit = true;
      _selected = 0;
    });
  }

  void _cancelExitConfirmation() {
    setState(() {
      _confirmingExit = false;
      _selected = 0;
    });
  }

  /// Stops emulating while the app is in the background, and picks up again on
  /// return.
  ///
  /// Deliberately does NOT save state: a save is destructive and belongs to a
  /// choice the user made, not to a Home button press.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) _timeCoreMessage();
    // Nothing is running before the texture exists, and resuming then would
    // start a session the load path has not finished setting up.
    if (_textureId == null || _exiting) return;
    switch (state) {
      case AppLifecycleState.resumed:
        // The overlay is the one pause the user can see, so it decides
        // whether coming back to the app should start the game moving again.
        if (!_overlayOpen && !_hasNoUsableInput) _player.resume();
      case AppLifecycleState.inactive:
        // Transient and common (a system dialog, the volume panel). Pausing
        // here would flicker the game for events the user never left for.
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _pauseGame();
    }
  }

  void _toggleOverlay() {
    if (_textureId == null || _savingForExit) return;
    if (_overlayOpen) {
      _overlayBack();
    } else {
      _pauseGame();
      if (usesOnScreenControls) {
        // The pad leaves the tree while the menu is open, so its fingers never
        // get an up event. Release whatever it was holding.
        _onTouchMask(0);
        _onTouchSticks(Offset.zero, Offset.zero);
        _onTouchPointer(false, 0, 0);
      }
      setState(() {
        _overlayOpen = true;
        _selected = 0;
      });
      unawaited(AndroidGamepadChannel.setOverlayOpen(true));
    }
  }

  /// Change quand la personne passe à autre chose : elle reprend la partie, ou
  /// lance une autre action du menu. La fin d'une attente plus ancienne n'a
  /// alors plus rien à faire au jeu.
  int _menuTurn = 0;

  /// Le tour de la dernière sauvegarde demandée au chargement, et celui de la
  /// dernière relance demandée : une demande répétée ne se plaint pas.
  int _loadTurn = 0;
  int _restartTurn = 0;

  /// L'attente commencée au tour [turn] finit sur le menu où elle est partie.
  /// Sinon la personne joue déjà, ou répond à une question, ou lit une autre
  /// page.
  bool _stillInMenu(int turn) =>
      mounted &&
      !_exiting &&
      !_savingForExit &&
      turn == _menuTurn &&
      _overlayOpen &&
      !_confirmingExit &&
      !_settingsOpen &&
      !_controllerMappingOpen;

  /// Referme le menu après l'attente commencée au tour [turn], s'il est resté
  /// tel quel. Rend faux si la personne est ailleurs.
  bool _closeOverlayAfter(int turn) {
    if (!_stillInMenu(turn)) return false;
    _closeOverlay();
    return true;
  }

  /// Ce qui n'a pas été fait parce que la personne est passée à autre chose.
  void _sayLeftAside(String message) {
    if (_exiting || _savingForExit || _error != null) return;
    _showTransientMessage(message, duration: const Duration(seconds: 6));
  }

  void _leaveOverlay() {
    _menuTurn++;
    if (_loadToConfirm?.stored ?? false) _leaveStoredSave();
    // « Celle du jeu », ou Retour.
    if (_choosingSave) _notTaken();
    _loadToConfirm = null;
    _overlayOpen = false;
    _settingsOpen = false;
    _controllerMappingOpen = false;
    _confirmingExit = false;
    _choosingSave = false;
    _confirmingControllerMappingExit = false;
    _controllerMappingExitWarning = '';
    _pickerOption = null;
  }

  void _closeOverlay() {
    setState(_leaveOverlay);
    unawaited(AndroidGamepadChannel.setOverlayOpen(false));
    _player.resume();
  }

  void _moveSelection(int delta) {
    final int count;
    final int current;
    final ScrollController controller;
    if (_pickerOpen) {
      count = _options[_pickerOption!].choices.length;
      current = _pickerSelected;
      controller = _pickerScroll;
    } else if (_settingsOpen) {
      count = _options.length;
      current = _settingsSelected;
      controller = _settingsScroll;
    } else {
      count = _actions().length;
      current = _selected;
      controller = _overlayScroll;
    }
    if (count == 0) return;
    final wrapped = wrapGamePlaybackMenuSelection(current, delta, count);
    setState(() {
      if (_pickerOpen) {
        _pickerSelected = wrapped;
      } else if (_settingsOpen) {
        _settingsSelected = wrapped;
      } else {
        _selected = wrapped;
      }
    });
    ensureGamePlaybackMenuSelectionVisible(
      controller,
      wrapped,
      rowExtent: _rowExtent,
    );
  }

  void _confirm() {
    if (_savingForExit) return;
    if (_pickerOpen) {
      _applyPicker();
    } else if (_settingsOpen) {
      if (_options.isNotEmpty && _settingsSelected < _options.length) {
        _openPicker(_settingsSelected);
      }
    } else {
      final actions = _actions();
      if (_selected < actions.length) actions[_selected].onSelect();
    }
  }

  // Left and right still cycle the highlighted setting in place, a quick tweak
  // for anyone on a d-pad who doesn't want the full picker.
  void _changeValue(int delta) {
    if (!_settingsOpen || _pickerOpen || _options.isEmpty) return;
    final opt = _options[_settingsSelected];
    if (opt.choices.length < 2) return;
    var idx = opt.choices.indexOf(opt.current) + delta;
    idx %= opt.choices.length;
    if (idx < 0) idx += opt.choices.length;
    _applyOption(_settingsSelected, opt.choices[idx]);
  }

  // Opens the value list for a setting so its choices can be seen and picked.
  void _openPicker(int optionIndex) {
    final opt = _options[optionIndex];
    if (opt.choices.length < 2) return;
    setState(() {
      _pickerOption = optionIndex;
      _pickerSelected = opt.choices
          .indexOf(opt.current)
          .clamp(0, opt.choices.length - 1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pickerOpen) {
        ensureGamePlaybackMenuSelectionVisible(
          _pickerScroll,
          _pickerSelected,
          rowExtent: _rowExtent,
        );
      }
    });
  }

  void _applyPicker() {
    final index = _pickerOption;
    if (index == null) return;
    _applyOption(index, _options[index].choices[_pickerSelected]);
    setState(() => _pickerOption = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _settingsOpen) {
        centerGamePlaybackMenuSelection(
          _settingsScroll,
          _settingsSelected,
          rowExtent: _rowExtent,
        );
      }
    });
  }

  /// Les réglages changés dans ce jeu, et jusqu'où le joueur est tranquille :
  /// enregistrés, ou il sait que non.
  int _optionChanges = 0;
  int _optionChangesSettled = 0;

  void _settleOptions(int upTo) {
    if (upTo > _optionChangesSettled) _optionChangesSettled = upTo;
  }

  void _applyOption(int optionIndex, String value) {
    _optionChanges++;
    final opt = _options[optionIndex];
    _player.setOption(opt.id, value);
    setState(() {
      _options[optionIndex] = GameCoreOption(
        id: opt.id,
        label: opt.label,
        current: value,
        choices: opt.choices,
      );
    });
    // Persist on every change so settings survive leaving by any route, not
    // only the menu Exit. Leaving through the system Home button never reaches
    // _exit.
    unawaited(_persistOptions());
  }

  /// Emulator settings are stored per game, not per core.
  ///
  /// Cores publish per-game options -- FBNeo's dipswitches are per driver -- so
  /// a single document per core cannot hold two games' settings at once.
  /// Confirmed on device: BurgerTime's lives reverted after merely loading and
  /// exiting Spy Hunter, with no setting changed there, because that exit
  /// rewrote the shared document from Spy Hunter's options alone. Per-game ids
  /// remove the sharing rather than arbitrate it.
  /// Emulator settings are per game AND per device.
  ///
  /// Per device because they are not all portable: a colour depth or frame
  /// skip that is right on the Shield can be wrong on weaker hardware, and a
  /// setting that follows the user onto a slower box makes that box worse.
  /// Game-configuration options (dipswitches) would be safe to share, but
  /// libretro gives no way to tell the two classes apart, so the whole
  /// document stays local rather than guessing wrong in the harmful direction.
  String _gameOptionsSaveId(String coreId) {
    final base = 'moonfin-native-$coreId-${widget.gameId}';
    // Device games keep their settings on the device, so they are already
    // per device.
    if (_isLocalGame) return base;
    final deviceId = _client.deviceInfo.id;
    return deviceId.isEmpty ? base : '$base-$deviceId';
  }

  /// The pre-per-device id. Read as a fallback so settings saved before this
  /// split still apply; never written to.
  String _legacyGameOptionsSaveId(String coreId) =>
      'moonfin-native-$coreId-${widget.gameId}';

  /// The pre-per-game id, read for its values when a game has no document of
  /// its own. Never written to; see [_loadSettings].
  static String _legacyCoreOptionsSaveId(String coreId) =>
      'moonfin-native-$coreId';

  /// False when this game's settings could not be READ this session, which
  /// would make a write a blind overwrite of settings we never saw.
  bool _coreOptionsReadable = true;

  /// The one place emulator settings are written, so the retry policy and the
  /// save id cannot drift between the menu path and the exit path.
  ///
  /// A whole-document write is correct here because the document belongs to
  /// one game and [options] is that game's complete option set -- both callers
  /// enumerate what the core published for the loaded content.
  ///
  /// [backoff] is shortened on exit: a user leaving the game should not wait
  /// out a full retry ladder for a settings write.
  Future<void> _writeOptions(
    GamesApi games,
    String coreId,
    Iterable<MapEntry<String, String>> options, {
    List<Duration> backoff = defaultSettingsSaveBackoff,
  }) {
    if (!_coreOptionsReadable) {
      throw StateError('emulator settings were not readable this session');
    }
    return retryOnTransientFailure(
      () => games.putSave(
        _gameOptionsSaveId(coreId),
        options.map((e) => '${e.key}=${e.value}').join('\n').codeUnits,
        kind: 'settings',
      ),
      backoff: backoff,
    );
  }

  /// Before a restart: a silent server must not hold it back for minutes. The
  /// write goes on in the background and reports its own failure.
  Future<void> _persistOptionsBriefly() =>
      _persistOptions().timeout(const Duration(seconds: 4), onTimeout: () {});

  Future<void> _persistOptions() async {
    final games = _gamesApi;
    final coreId = libretroCoreId(widget.core);
    if (games == null || coreId == null || _options.isEmpty) return;
    final upTo = _optionChanges;
    if (!_coreOptionsReadable) {
      _settleOptions(upTo);
      _showTransientMessage(
        'Impossible de lire les réglages enregistrés : ils ne sont pas remplacés.',
      );
      return;
    }
    try {
      await _writeOptions(
        games,
        coreId,
        _options.map((o) => MapEntry(o.id, o.current)),
      );
      _settleOptions(upTo);
    } catch (_) {
      // En train de partir : [_exit] réessaie, et la fiche le dira.
      if (!mounted || _exiting) return;
      _settleOptions(upTo);
      // The option is live in the core either way, but it will be back to its
      // old value next launch, and only the user can decide to redo it.
      _showTransientMessage('Réglage appliqué pour cette partie, mais pas enregistré.');
    }
  }

  /// L'envoi en route, et le tour du menu où il est parti.
  Future<bool>? _sending;
  int _sendingTurn = 0;

  /// La partie en route est celle qu'on a sous les yeux : le jeu n'a pas bougé
  /// depuis.
  bool get _sendingThisState => _sending != null && _sendingTurn == _menuTurn;

  /// « Déjà en train de se sauvegarder », dit une fois par envoi : les phrases
  /// attendent leur tour, et parleraient encore une fois la partie sauvegardée.
  bool _sendingSaid = false;

  /// True only when the state actually reached the server.
  Future<bool> _persistState() {
    _sendingSaid = false;
    late final Future<bool> sending;
    sending = _sendState(_sending).whenComplete(() {
      if (identical(_sending, sending)) _sending = null;
    });
    _sending = sending;
    _sendingTurn = _menuTurn;
    return sending;
  }

  /// [before] : l'envoi d'avant. De front, sa partie plus vieille pourrait
  /// arriver en dernier et rester.
  Future<bool> _sendState(Future<bool>? before) async {
    final told = _unreadSave.announced;
    _saveRefusal = null;
    // Dernier filet : rien d'ici ne remplace la sauvegarde d'un invité.
    if (_leavesSaveAlone) return false;
    final games = _gamesApi;
    final bytes = await _player.saveState();
    if (bytes == null || bytes.isEmpty || games == null) return false;
    // La pile qui va avec cet état, lue tout de suite : l'envoi peut traîner, et
    // le joueur a le droit de fermer le menu et de sauvegarder dans le jeu.
    final pile = _pileMark;
    final seen = pile?.current();
    try {
      await before;
    } catch (_) {
      // Celui-là a déjà dit son échec.
    }
    final romm = games is RommGamesApi;
    _saveRefusal = await _unreadSave.refusal(
      () => _fetchStoredSave(games),
      told: told,
      keepsOthers: romm,
    );
    if (_saveRefusal != null) return false;
    // Jamais à l'aveugle : une sauvegarde pas encore lue (nouvelle partie) l'est
    // d'abord, pour rester « d'avant ». Celle que le lancement n'a pas pu lire,
    // RomM la met de côté lui-même tant que personne ici ne l'a lue.
    if (!_storedSaveKnown && !(romm && _unreadSave.unread)) {
      try {
        await _fetchStoredSave(games);
      } catch (_) {
        // RomM garde aussi la partie sur l'appareil : refuser la ferait perdre
        // pour rien.
        if (!romm) {
          _saveRefusal = UnreadSave.silent.refusal;
          return false;
        }
      }
    }
    await _keepStoredSave();
    if (games is LocalDeviceGamesApi || romm) {
      await writeOrMakeRoom(
        () => games.putSave(_stateKey, bytes),
        _dropPreviousSave,
      );
    } else {
      await games.putSave(_stateKey, bytes);
    }
    _storedSave = bytes;
    _storedSaveKnown = true;
    _unreadSave.settled();
    if (pile != null) {
      unawaited(seen!.then((value) => pile.remember(seen: value)));
    }
    return true;
  }

  /// [after] : ce que devient le jeu.
  void _sayNotSaved([String after = '']) {
    final refusal = _saveRefusal;
    _showTransientMessage(
      '${refusal ?? 'Impossible de sauvegarder la partie.'}$after',
      duration: Duration(seconds: refusal == null ? 3 : 8),
      now: refusal != null,
    );
  }

  Future<void> _saveState() async {
    if (_sendingThisState) {
      if (_sendingSaid) return;
      _sendingSaid = true;
      _showTransientMessage('Ta partie est déjà en train de se sauvegarder.');
      return;
    }
    final turn = ++_menuTurn;
    var saved = false;
    try {
      saved = await _persistState();
    } catch (_) {
      // Le joueur le sait juste après, comme pour un état vide.
    }
    // « Sauvegarder et quitter » attend ce même envoi : il en dit la fin.
    if (_savingForExit && !_exiting) return;
    if (_exiting || !mounted) {
      _sayLateSaveEnd(saved);
      return;
    }
    // Gardée ici faute de RomM : dit maintenant, le joueur éteint parfois sans
    // repasser par la fiche.
    final kept = saved && mounted && _gamesApi is RommGamesApi
        ? RommGamesApi.takeKeptNotice()
        : null;
    final closed = _closeOverlayAfter(turn);
    if (!saved) {
      _sayNotSaved();
    } else if (kept != null) {
      _showTransientMessage(kept, duration: const Duration(seconds: 8));
    } else if (!closed && _error == null) {
      // Le menu qui se referme le disait.
      _showTransientMessage('Partie sauvegardée.');
    }
  }

  void _sayLateSaveEnd(bool saved) => sayLateSaveEnd(
    gameId: widget.gameId,
    saved: saved,
    romm: _gamesApi is RommGamesApi,
    gone: _gone || !mounted,
    refused: _saveRefusal != null,
  );

  /// Leaves only once the state is stored. Exiting on a failed save is the
  /// exact outcome the exit warning exists to prevent, so a failure keeps the
  /// game running and says so.
  Future<void> _saveAndExit() async {
    if (_exiting || _savingForExit) return;
    setState(() => _savingForExit = true);
    var saved = false;
    try {
      // « Sauvegarder », puis « Quitter » : cette partie-là est déjà en route.
      final sending = _sendingThisState ? _sending : null;
      saved = await (sending ?? _persistState());
    } catch (_) {
      saved = false;
    }
    // Une demande d'Android a ouvert une autre page par-dessus le jeu.
    if (!mounted) {
      _sayLateSaveEnd(saved);
      return;
    }
    if (saved) {
      await _exit(stateSaved: true);
      return;
    }
    setState(() => _savingForExit = false);
    if (_error != null) return;
    _sayNotSaved(' Le jeu reste ouvert.');
  }

  Future<bool> _sendingArrived() => sendingArrived(
    _sending,
    onSlow: () => _showTransientMessage('Ta partie finit de se sauvegarder…'),
  );

  Future<void> _loadState() => _loadFrom(() async {
    final games = _gamesApi;
    return games == null ? null : await _fetchStoredSave(games);
  }, stored: true);

  /// La sauvegarde remplacée en dernier. Rien n'est écrit : la sauvegarde
  /// rangée ne change que si le joueur sauvegarde ensuite.
  Future<void> _loadPreviousSave() => _loadFrom(
    () async => (await _previousSaves()).getSave(_previousSaveKey),
  );

  /// [stored] : [read] rend la sauvegarde rangée, celle de [_unreadSave].
  /// [confirmed] : le joueur sait qu'elle remplace aussi celle du jeu.
  Future<void> _loadFrom(
    Future<List<int>?> Function() read, {
    bool stored = false,
    bool confirmed = false,
  }) async {
    final turn = _loadTurn = ++_menuTurn;
    try {
      // Une partie encore en route est celle qu'on veut reprendre.
      if (!await _sendingArrived()) {
        if (turn == _loadTurn) {
          _sayLeftAside(
            'Ta partie n\'est pas sauvegardée : l\'ancienne n\'a pas été chargée.',
          );
        }
        return;
      }
      final save = await read();
      final erasesPile =
          !confirmed &&
          save != null &&
          save.isNotEmpty &&
          // L'émulateur DS range la pile un peu après : en pause, une sauvegarde
          // toute fraîche n'est pas encore sur le disque.
          (_writesOwnPile ||
              (await _pileMark?.news() ?? GamePileNews.none) !=
                  GamePileNews.none);
      final before = await _pileBeforeLoad();
      if (save == null || save.isEmpty) {
        if (stored) _unreadSave.settled();
        _showTransientMessage('Aucune sauvegarde pour ce jeu.');
      } else if (!_stillInMenu(turn)) {
        if (stored) _leaveStoredSave();
        // Elle remplacerait ce qu'on vient de jouer.
        if (turn == _loadTurn) {
          _sayLeftAside(
            'Ta sauvegarde est arrivée trop tard : elle n\'a pas été chargée, '
            'ta partie reste comme elle est.',
          );
        }
      } else if (erasesPile) {
        // Un autre tour : la fin de cette attente ne ferme pas la question.
        _menuTurn++;
        setState(() {
          _loadToConfirm = (save: save, stored: stored);
          _selected = 0;
        });
      } else if (!await _player.loadState(Uint8List.fromList(save))) {
        if (stored) _leaveStoredSave();
        _showTransientMessage(
          'Cette sauvegarde ne marche pas avec cet émulateur.',
        );
      } else {
        if (stored) _unreadSave.settled();
        _rememberPile(before: before);
      }
    } catch (_) {
      // Lue, peut-être, avant que l'émulateur échoue.
      if (stored) _notTaken();
      _showTransientMessage('Impossible de charger la sauvegarde.');
    } finally {
      _closeOverlayAfter(turn);
    }
  }

  void _leaveStoredSave() {
    _unreadSave.leftAside();
    _notTaken();
  }

  Future<void> _restart() async {
    final turn = _restartTurn = ++_menuTurn;
    // Dès l'appui : raté pendant que les réglages s'enregistrent, l'envoi ne
    // se verrait plus.
    final arrived = _sendingArrived();
    try {
      // _applyOption persists in the background. Re-send and flush the
      // visible values here so an immediate restart cannot race that
      // best-effort write.
      for (final option in _options) {
        await _player.setOption(option.id, option.current);
      }
      await _persistOptionsBriefly();
      if (!await arrived || !_stillInMenu(turn)) {
        if (turn == _restartTurn) {
          _sayLeftAside(
            'Le jeu n\'a pas recommencé : ta partie reste comme elle est.',
          );
        }
        return;
      }
      await _player.restart();
      _ownGameAfterRestart();
    } on PlatformException catch (e) {
      _showTransientMessage(
        e.code == 'restart_unavailable'
            ? 'Cet émulateur ne permet pas de recommencer.'
            : 'Impossible de recommencer.',
      );
    } catch (_) {
      _showTransientMessage('Impossible de recommencer.');
    } finally {
      _closeOverlayAfter(turn);
    }
  }

  /// Le réglage du premier lancement : celui de VJOD quand il en pose un (sans
  /// lui, l'écran tactile de la DS ne répond plus), sinon celui du moteur, la
  /// première valeur de la liste.
  String _firstLaunchValue(GameCoreOption option) {
    final coreId = libretroCoreId(widget.core);
    final ours = coreId == null
        ? null
        : withCoreOptionDefaults(coreId, const {})?[option.id];
    return ours != null && option.choices.contains(ours)
        ? ours
        : option.choices.first;
  }

  /// Sans les réglages imposés par VJOD.
  Iterable<GameCoreOption> _shownOptions(List<GameCoreOption> options) {
    final coreId = libretroCoreId(widget.core);
    return options.where(
      (o) => coreId == null || !isRequiredCoreOption(coreId, o.id),
    );
  }

  // Restart immediately because many cores only read these during initialization.
  Future<void> _resetEmulatorSettings() async {
    final turn = _restartTurn = ++_menuTurn;
    // Dès l'appui, comme « Recommencer ».
    final arrived = _sendingArrived();
    try {
      final options = await _player.getOptions();
      if (options.isEmpty) return;
      for (final option in options) {
        await _player.setOption(option.id, _firstLaunchValue(option));
      }
      if (!mounted) return;
      _optionChanges++;
      setState(() {
        _options = _shownOptions(options)
            .map(
              (option) => GameCoreOption(
                id: option.id,
                label: option.label,
                current: _firstLaunchValue(option),
                choices: option.choices,
              ),
            )
            .toList(growable: false);
      });
      await _persistOptionsBriefly();
      if (!await arrived || !_stillInMenu(turn)) {
        if (turn == _restartTurn) {
          _sayLeftAside(
            'Réglages réinitialisés, sans relancer ta partie : « Recommencer » '
            'les applique tous.',
          );
        }
        return;
      }
      await _player.restart();
      _ownGameAfterRestart();
    } catch (_) {
      _showTransientMessage('Impossible de réinitialiser les réglages de l\'émulateur.');
    } finally {
      _closeOverlayAfter(turn);
    }
  }

  // Resume first so the running core samples the pulse, then send the button.
  void _pressButton(int index) {
    _closeOverlay();
    _player.pulseButton(index);
  }

  void _toggleFastForward() {
    _fastForward = _fastForward > 1 ? 1 : 2;
    _player.setFastForward(_fastForward);
    setState(() {});
  }

  Future<void> _openSettings() async {
    final turn = _menuTurn;
    // Invoked as an unawaited VoidCallback from the overlay, and unlike its
    // sibling action methods, getOptions() does not swallow its own errors --
    // a throwing core would otherwise surface as an unhandled async error
    // with no feedback to the player.
    List<GameCoreOption> options;
    try {
      options = await _player.getOptions();
    } catch (_) {
      if (mounted) _showTransientMessage('Impossible de charger les réglages de l\'émulateur.');
      return;
    }
    if (!_stillInMenu(turn)) return;
    setState(() {
      _options = _shownOptions(options).toList();
      _settingsOpen = true;
      _settingsSelected = 0;
    });
  }

  /// The controllers that can be remapped on this platform.
  ///
  /// Android asks its gamepad channel, which is also what applies the mapping.
  /// Windows and Linux ask the gamepads package, since on those platforms the
  /// mapping is applied here in Dart. Apple platforms bind their buttons in
  /// Swift and have no remapping, so they report nothing and the menu entry is
  /// hidden.
  Future<List<NativeControllerDevice>> _remappableDevices() async {
    if (PlatformDetection.isAndroid) {
      final rawDevices = await AndroidGamepadChannel.getNativeGamepadDevices();
      return rawDevices
          .map(NativeControllerDevice.fromMap)
          .where((device) => device.id.isNotEmpty)
          .toList(growable: false);
    }
    if (!_readsGamepadsInDart) return const [];
    final pads = await Gamepads.list();
    return pads
        .where((pad) => pad.id.isNotEmpty)
        .map(
          (pad) => NativeControllerDevice(
            id: desktopControllerDeviceId(pad.id),
            name: pad.name.isEmpty ? 'Manette ${pad.id}' : pad.name,
            connectionId: desktopControllerDeviceId(pad.id),
          ),
        )
        .toList(growable: false);
  }

  Future<void> _loadControllerMappings(GamesApi games) async {
    // Assignments are pushed before the core starts, so the native registry
    // allocates ports from the user's choice on the first pass rather than
    // reshuffling everyone a moment after the game appears.
    final assignmentLoad = await loadControllerPlayerAssignmentsChecked(games);
    _controllerAssignments = assignmentLoad.assignments;
    _controllerAssignmentsReachable = assignmentLoad.reachable;
    await _syncControllerAssignments();
    await _refreshControllerMappings(games: games);
  }

  /// Re-reads what the core calls each button. Cores re-send their input
  /// descriptors after a port's device type changes, so this runs after every
  /// controller-type change as well as at load.
  Future<void> _refreshInputDescriptors() async {
    try {
      final descriptors = await _player.getInputDescriptors();
      if (!mounted) return;
      setState(() => _inputDescriptors = descriptors);
    } catch (error) {
      // Descriptions are a labelling nicety; without them the mapping screen
      // shows bare button names, which is what it always did.
      debugPrint(
        '[NativeGamePlayerScreen] Could not read input descriptors: $error',
      );
    }
  }

  Future<void> _syncControllerAssignments([
    NativeControllerPlayerAssignments? assignments,
  ]) async {
    if (!PlatformDetection.isAndroid) return;
    await AndroidGamepadChannel.setControllerAssignments(
      (assignments ?? _controllerAssignments).toJson(),
    );
  }

  /// Applies an edited player assignment: native first so the ports move
  /// immediately, then persisted, then the device list is re-read so the UI
  /// shows the slots the registry actually handed out.
  Future<void> _onControllerAssignmentsChanged(
    NativeControllerPlayerAssignments assignments,
  ) async {
    setState(() => _controllerAssignments = assignments);
    // The mapping panel intentionally does not await its callback so its
    // player picker closes instantly. Keep those writes ordered here, and let
    // a top-level Back await this tail before checking the native allocation.
    final previous = _controllerAssignmentUpdate;
    final update = _applyControllerAssignments(assignments, previous);
    _controllerAssignmentUpdate = update;
    return update;
  }

  Future<void> _applyControllerAssignments(
    NativeControllerPlayerAssignments assignments,
    Future<void> previous,
  ) async {
    try {
      await previous;
    } catch (_) {
      // A later edit still deserves a chance to reach the native registry.
    }
    await _syncControllerAssignments(assignments);
    final games = _gamesApi;
    if (games != null) {
      if (!_controllerAssignmentsReachable) {
        // An empty fallback after a failed read is not the stored truth. Keep
        // the native assignment live, but never replace pins we could not see.
        _showTransientMessage(
          'Impossible de lire l\'attribution des joueurs : elle n\'est pas remplacée.',
        );
      } else {
        try {
          await saveControllerPlayerAssignments(games, assignments);
        } catch (error) {
          // The assignment is live for this session. This edit is made from
          // the controller menu, not mid-game, so a transient line there is
          // the cheaper surprise -- cheaper than the pin being silently gone
          // at the next launch.
          debugPrint(
            '[NativeGamePlayerScreen] Could not save player assignment: $error',
          );
          _showTransientMessage(
            'Attribution des joueurs appliquée pour cette partie, mais pas enregistrée sur le serveur.',
          );
        }
      }
    }
    await _refreshControllerMappings();
  }

  /// Closes the mapping screen, unless a fresh native allocation says Player
  /// 1 has no connected assignable controller. This runs only after the panel
  /// declined to consume Back, so its submenus retain their ordinary Back
  /// behaviour.
  Future<void> _requestControllerMappingClose() async {
    if (_confirmingControllerMappingExit || !_controllerMappingOpen) return;
    try {
      await _controllerAssignmentUpdate;
    } catch (_) {
      // The edit already reported its save failure; still inspect the live
      // allocation, which is the source of truth for this warning.
    }
    if (!mounted || !_controllerMappingOpen) return;

    if (!PlatformDetection.isAndroid) {
      _closeControllerMapping();
      return;
    }

    late final List<NativeControllerDevice> devices;
    try {
      devices = await _remappableDevices();
    } catch (error) {
      debugPrint(
        '[NativeGamePlayerScreen] Could not verify Player 1 allocation: $error',
      );
      if (!mounted || !_controllerMappingOpen) return;
      _showControllerMappingExitConfirmation(
        'Impossible de vérifier si le joueur 1 a une manette '
        'connectée.',
      );
      return;
    }
    if (!mounted || !_controllerMappingOpen) return;
    final pinnedPlayerOne = _controllerAssignments.profileIdByPlayer[1];
    final reason = playerOneWarningFor(
      devices,
      pinnedPlayerOneProfileId: pinnedPlayerOne,
    );
    if (reason == null) {
      _closeControllerMapping();
      return;
    }

    final hasRemote = devices.any(
      (device) =>
          device.deviceClass == NativeControllerDeviceClass.remote &&
          !device.supported,
    );
    final hasKeyboard = devices.any(
      (device) =>
          device.deviceClass == NativeControllerDeviceClass.keyboard &&
          !device.supported,
    );
    // Say what WILL happen, not only what is missing: a remote does play as
    // Player 1, just poorly, and that is the part worth knowing.
    final fallback = switch ((hasRemote, hasKeyboard)) {
      (true, _) => 'La télécommande jouera en joueur 1, ce qui est très limité.',
      (false, true) =>
        'Le clavier jouera en joueur 1, ce qui est très limité.',
      (false, false) => 'Le joueur 1 n\'aura aucune commande.',
    };
    _controllerDevices = devices;
    final warning = switch (reason) {
      PlayerOneWarning.assignedControllerMissing =>
        "Player 1's assigned controller is not connected, but another "
            'gamepad is.',
      PlayerOneWarning.gamepadNotAssigned =>
        'Une manette est connectée, mais aucune n\'est attribuée au joueur 1.',
    };
    _showControllerMappingExitConfirmation(
      '$warning $fallback',
      leaveLabel: hasRemote
          ? 'Télécommande pour le joueur 1'
          : hasKeyboard
          ? 'Clavier pour le joueur 1'
          : 'Quitter sans joueur 1',
    );
  }

  void _showControllerMappingExitConfirmation(
    String warning, {
    String leaveLabel = 'Quitter quand même',
  }) {
    if (!mounted) return;
    setState(() {
      _controllerMappingExitLeaveLabel = leaveLabel;
      _controllerMappingExitWarning = warning;
      _confirmingControllerMappingExit = true;
      _selected = 0;
    });
  }

  void _cancelControllerMappingExitConfirmation() {
    setState(() {
      _confirmingControllerMappingExit = false;
      _controllerMappingExitWarning = '';
      _selected = 0;
    });
  }

  void _closeControllerMapping() {
    if (!mounted) return;
    final returnSelection = _controllerMappingReturnSelection;
    setState(() {
      _controllerMappingOpen = false;
      _confirmingControllerMappingExit = false;
      _controllerMappingExitWarning = '';
      if (returnSelection != null) _selected = returnSelection;
    });
    _controllerMappingReturnSelection = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _overlayOpen) {
        centerGamePlaybackMenuSelection(
          _overlayScroll,
          _selected,
          rowExtent: _rowExtent,
        );
      }
    });
  }

  Future<void> _refreshControllerMappings({GamesApi? games}) async {
    final generation = ++_controllerRefreshGeneration;
    try {
      final api = games ?? _gamesApi;
      if (api == null) return;
      final devices = await _remappableDevices();
      final profileIds = devices.map((device) => device.id).toSet();
      // Keep active-session edits while a hot-plug refresh discovers a new
      // profile. Persisted reads are only needed for profiles not already
      // present; otherwise a delayed refresh could visibly revert a mapping
      // that was just captured in this session.
      final mappings = <String, NativeControllerMapping>{
        ..._controllerMappings,
      };
      final loaded = await Future.wait(
        profileIds
            .where((id) => !mappings.containsKey(id))
            .map(
              (id) async =>
                  MapEntry(id, await loadControllerMappingChecked(api, id)),
            ),
      );
      if (!mounted || generation != _controllerRefreshGeneration) return;
      final currentMappings = _controllerMappings;
      mappings
        ..clear()
        ..addAll(currentMappings);
      for (final entry in loaded) {
        if (currentMappings.containsKey(entry.key)) continue;
        if (!entry.value.reachable) {
          // The read failed, so we do NOT know this pad's bindings. Leaving it
          // out means the screen shows nothing to edit rather than showing
          // defaults that a later edit would persist over the real mapping.
          _unreadableMappingProfiles.add(entry.key);
          continue;
        }
        _unreadableMappingProfiles.remove(entry.key);
        mappings[entry.key] = entry.value.mapping;
      }
      final coreId = libretroCoreId(widget.core);
      final repairedProfiles = <String>{};
      if (coreId != null && _controllerTypesByPort.isNotEmpty) {
        for (final device in devices) {
          final port = device.port;
          final mapping = mappings[device.id];
          if (port == null || mapping == null) continue;
          final selected = mapping.controllerTypeForCore(coreId);
          if (!_isControllerTypeSupportedAtPort(
            coreId,
            port,
            selected,
            _controllerTypesByPort,
          )) {
            mappings[device.id] = mapping.withControllerType(
              coreId,
              retroDeviceJoypad,
            );
            repairedProfiles.add(device.id);
          }
        }
      }
      setState(() {
        _controllerDevices = devices;
        _controllerMappings = Map.unmodifiable(mappings);
      });
      // Sauf si le joueur lui a réservé une place : le téléphone la lui laisse.
      _phonePads?.giveWay();
      await _syncControllerMappings();
      if (_controllerTypesByPort.isNotEmpty) {
        await _syncControllerTypes();
      }
      await Future.wait(
        repairedProfiles.map((deviceId) async {
          try {
            await saveControllerMapping(api, deviceId, mappings[deviceId]!);
          } catch (_) {
            // The repaired Auto setting remains active for this session.
          }
        }),
      );
    } catch (error) {
      debugPrint('[NativeGamePlayerScreen] Controller refresh failed: $error');
    }
  }

  /// Resolved for the current game here rather than natively, because the
  /// Android parser reads one flat table per profile. Stick snap is resolved
  /// the same way just below.
  String _controllerMappingsJson() =>
      controllerMappingsPayload(_controllerMappings, widget.gameId);

  /// Pushes the mappings to whatever applies them.
  ///
  /// Only Android has a native side to tell: it filters KeyEvents before they
  /// ever reach Dart. On Windows and Linux nothing needs pushing, because
  /// [_bitForGamepadButton] consults [_controllerMappings] directly as each
  /// event arrives.
  Future<void> _syncControllerMappings() async {
    if (!PlatformDetection.isAndroid) return;
    await AndroidGamepadChannel.setControllerMapping(_controllerMappingsJson());
    await AndroidGamepadChannel.setStickSnap({
      for (final entry in _controllerMappings.entries)
        entry.key: entry.value.snapForGame(widget.gameId).wireName,
    });
  }

  /// Reads every advertisement for Moonfin's routable ports, including device
  /// types the current UI cannot offer yet. The native host also logs entries
  /// for extra ports, while Dart retains the routable entries unfiltered.
  Future<void> _loadControllerTypes(String coreId, GamesApi games) async {
    final advertised = await _player.getControllerTypes();
    final byPort = <int, List<CoreControllerType>>{};
    for (final type in advertised) {
      byPort.putIfAbsent(type.port, () => []).add(type);
    }

    final next = <String, NativeControllerMapping>{..._controllerMappings};
    final changedProfiles = <String>{};
    // No advertisement can mean a legacy runner. Keep a saved choice in that
    // case; a non-empty current advertisement is what proves an old alternate
    // is no longer valid for this core/port.
    if (advertised.isNotEmpty) {
      for (final device in _controllerDevices) {
        final port = device.port;
        final mapping = next[device.id];
        if (port == null || mapping == null) continue;
        final selected = mapping.controllerTypeForCore(coreId);
        if (selected == retroDeviceJoypad) continue;
        if (!_isControllerTypeSupportedAtPort(coreId, port, selected, byPort)) {
          next[device.id] = mapping.withControllerType(
            coreId,
            retroDeviceJoypad,
          );
          changedProfiles.add(device.id);
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _controllerTypesByPort = Map<int, List<CoreControllerType>>.unmodifiable({
        for (final entry in byPort.entries)
          entry.key: List<CoreControllerType>.unmodifiable(entry.value),
      });
      _controllerMappings = Map.unmodifiable(next);
    });
    await _syncControllerTypes();
    await _refreshInputDescriptors();
    await Future.wait(
      changedProfiles.map((deviceId) async {
        try {
          await saveControllerMapping(games, deviceId, next[deviceId]!);
        } catch (_) {
          // Auto still applies for this session if repairing an obsolete saved
          // layout cannot be persisted right now.
        }
      }),
    );
  }

  /// Applies each profile's saved layout to its current session port. The
  /// native bridge maps [retroDeviceJoypad] to the core default.
  Future<void> _syncControllerTypes() async {
    final coreId = libretroCoreId(widget.core);
    if (coreId == null || _controllerTypesByPort.isEmpty) return;
    for (final device in _controllerDevices) {
      final port = device.port;
      if (!device.supported || port == null) continue;
      final mapping = _controllerMappings[device.id];
      final selected =
          mapping?.controllerTypeForCore(coreId) ?? retroDeviceJoypad;
      final type =
          _isControllerTypeSupportedAtPort(
            coreId,
            port,
            selected,
            _controllerTypesByPort,
          )
          ? selected
          : retroDeviceJoypad;
      await _player.setControllerType(port, type);
    }
  }

  bool _isControllerTypeSupportedAtPort(
    String coreId,
    int port,
    int deviceType,
    Map<int, List<CoreControllerType>> typesByPort,
  ) {
    if (deviceType == retroDeviceJoypad) return true;
    return typesByPort[port]?.any(
          (type) => type.id == deviceType && type.isSupportedForCore(coreId),
        ) ??
        false;
  }

  /// Profiles whose stored mapping could not be READ this session. Writing for
  /// one of these would overwrite bindings we never managed to see.
  final Set<String> _unreadableMappingProfiles = <String>{};

  /// Whether [deviceId]'s mapping may be written back to the server.
  ///
  /// Every mapping write must pass through this: a profile whose read failed
  /// holds a fallback, so writing it replaces bindings we never saw.
  bool _canPersistMapping(String deviceId) =>
      !_unreadableMappingProfiles.contains(deviceId);

  static const String _unreadableMappingMessage =
      'Impossible de lire les touches enregistrées : elles ne sont pas remplacées.';

  Future<void> _updateControllerMapping(
    String deviceId,
    NativeControllerMapping mapping,
  ) async {
    final games = _gamesApi;
    if (games == null) return;
    // Applied to the session first, so the panel's display and what the core
    // receives agree; only the write is refused.
    setState(() {
      _controllerMappings = Map.unmodifiable({
        ..._controllerMappings,
        deviceId: mapping,
      });
    });
    await _syncControllerMappings();
    if (!_canPersistMapping(deviceId)) {
      // Refusing is the safe half of the trade: the edit applies for this
      // session, but is not persisted over a mapping we failed to load.
      _showTransientMessage(_unreadableMappingMessage);
      return;
    }
    try {
      await saveControllerMapping(games, deviceId, mapping);
    } catch (_) {
      // The mapping is active for this session, but it will not survive the
      // exit, and only the user can decide whether to redo it later.
      _showTransientMessage('Touche enregistrée pour cette partie, mais pas sur le serveur.');
    }
  }

  Future<void> _updateControllerType(String deviceId, int deviceType) async {
    final games = _gamesApi;
    final coreId = libretroCoreId(widget.core);
    if (games == null || coreId == null) return;
    final device = _controllerDevices
        .where((item) => item.id == deviceId)
        .firstOrNull;
    if (device?.supported == true && device?.port != null) {
      try {
        await _player.setControllerType(device!.port!, deviceType);
      } catch (_) {
        _showTransientMessage('Ce type de manette n\'est pas pris en charge par cet émulateur.');
        return;
      }
    }
    final current =
        _controllerMappings[deviceId] ?? NativeControllerMapping.empty;
    final next = current.withControllerType(coreId, deviceType);
    setState(() {
      _controllerMappings = Map.unmodifiable({
        ..._controllerMappings,
        deviceId: next,
      });
    });
    if (!_canPersistMapping(deviceId)) {
      // The type is live on the port either way; the write is what would
      // destroy bindings this session never managed to read.
      _showTransientMessage(_unreadableMappingMessage);
      return;
    }
    try {
      await saveControllerMapping(games, deviceId, next);
    } catch (_) {
      // The layout stays applied for this session; say so rather than let the
      // user find it reverted at the next launch.
      _showTransientMessage(
        'Type de manette appliqué pour cette partie, mais pas enregistré sur le serveur.',
      );
    }
  }

  Future<void> _copyControllerMapping(String sourceDeviceId) async {
    final games = _gamesApi;
    final coreId = libretroCoreId(widget.core);
    if (games == null || coreId == null) return;
    final sourceDevice = _controllerDevices.firstWhere(
      (device) => device.id == sourceDeviceId,
      orElse: () => const NativeControllerDevice(id: '', name: ''),
    );
    if (!sourceDevice.supported || sourceDevice.port == null) return;
    final source = _controllerMappings[sourceDeviceId];
    if (source == null) return;
    final targetIds = _controllerDevices
        .where(
          (device) =>
              device.supported &&
              device.port != null &&
              device.id != sourceDeviceId,
        )
        .map((device) => device.id)
        .toSet();
    if (targetIds.isEmpty) return;
    final sourceType = source.controllerTypeForCore(coreId);
    final next = <String, NativeControllerMapping>{
      ..._controllerMappings,
      for (final target in _controllerDevices.where(
        (device) => targetIds.contains(device.id),
      ))
        target.id:
            (_controllerMappings[target.id] ?? NativeControllerMapping.empty)
                // Copies the table the user is looking at, and scopes it to
                // this game on the target too, so the copy cannot reach games
                // the user was not looking at.
                .withBindingsForGame(
                  widget.gameId,
                  source.bindingsForGame(widget.gameId),
                )
                .withControllerType(
              coreId,
              target.port != null &&
                      _isControllerTypeSupportedAtPort(
                        coreId,
                        target.port!,
                        sourceType,
                        _controllerTypesByPort,
                      )
                  ? sourceType
                  : retroDeviceJoypad,
            ),
    };
    if (mounted) {
      setState(() => _controllerMappings = Map.unmodifiable(next));
    } else {
      _controllerMappings = Map.unmodifiable(next);
    }
    await _syncControllerMappings();
    await _syncControllerTypes();
    // One profile failing to persist must not prevent other pads from
    // receiving the active-session mapping, so failures are counted rather
    // than thrown, and reported once instead of once per pad.
    var failed = 0;
    final writable = targetIds.where(_canPersistMapping).toSet();
    final skipped = targetIds.length - writable.length;
    await Future.wait(
      writable.map((id) async {
        try {
          await saveControllerMapping(games, id, next[id]!);
        } catch (_) {
          failed++;
        }
      }),
    );
    // Skipped and failed are different facts: one is a mapping we refused to
    // overwrite, the other a write that did not land.
    if (skipped > 0) {
      _showTransientMessage(_unreadableMappingMessage);
    }
    if (failed > 0) {
      _showTransientMessage(
        failed == writable.length
            ? 'Copié pour cette partie, mais pas enregistré sur le serveur.'
            : 'Copié, mais $failed manette(s) sur ${writable.length} '
                  'non enregistrée(s) sur le serveur.',
      );
    }
  }

  void _openControllerMapping() {
    setState(() {
      _controllerMappingReturnSelection = _selected;
      _controllerMappingOpen = true;
      _settingsOpen = false;
      _pickerOption = null;
    });
    unawaited(_refreshControllerMappings());
    // FBNeo sends SET_INPUT_DESCRIPTORS from the emulation thread a few ms
    // after load returns, so the read at load time saw nothing; re-read here.
    unawaited(_refreshInputDescriptors());
  }

  /// Quitte la partie. Ne sauvegarde jamais la progression de lui-même : le
  /// joueur l'a déjà fait ([stateSaved]) ou a choisi de s'en passer
  /// ([discard]).
  Future<void> _exit({bool stateSaved = false, bool discard = false}) async {
    if (_exiting) return;
    _exiting = true;
    final games = _gamesApi;
    // VJOD : plus rien de cette partie n'attend d'être envoyé.
    // Un match ou la partie d'un ami se rejoue souvent tout de suite : son
    // fichier reste, comme le ménage de [dispose] s'y attend.
    final progressOnServer = stateSaved || (discard && !_leavesSaveAlone);
    try {
      if (_textureId != null && games != null) {
        if (!_savingForExit) setState(() => _savingForExit = true);
        final options = await _player.getCurrentOptions();
        final coreId = libretroCoreId(widget.core);
        if (options.isNotEmpty && coreId != null) {
          // One short retry only: the user is leaving, so a long ladder here
          // would read as a hung exit. Capped too: against a silent server
          // each attempt waits up to 30 s behind a menu that no longer answers.
          await _writeOptions(
            games,
            coreId,
            options.entries,
            backoff: const [Duration(milliseconds: 250)],
          ).timeout(const Duration(seconds: 4));
        }
      }
    } catch (_) {
      // Exit must not be blocked by sync failures. A setting changed just
      // before leaving would come back to its old value without a word.
      if (_optionChangesSettled < _optionChanges) {
        final onDevice = games is LocalDeviceGamesApi || games is RommGamesApi;
        GameExitNotice.keep(
          widget.gameId,
          onDevice
              ? 'Le réglage de l\'émulateur n\'a pas été enregistré.'
              : 'Le réglage de l\'émulateur n\'a pas été enregistré : le '
                    'serveur ne répond pas.',
        );
      }
    }
    if (!_sessionStopped) {
      _sessionStopped = true;
      try {
        await _player.stop().timeout(const Duration(seconds: 3));
      } catch (_) {
        // The route must still be escapable when native teardown fails or stalls.
      }
    }
    if (shouldForgetServerGameFile(
      isLocalGame: _isLocalGame,
      progressOnServer: progressOnServer,
    )) {
      unawaited(_forgetServerGameFile());
    }
    try {
      await _restoreSystemUi();
    } finally {
      _leave();
    }
  }

  /// VJOD : drops the cached file of the server game just left, as a film
  /// leaves nothing behind. The next start fetches it again and restores the
  /// save state from the server.
  Future<void> _forgetServerGameFile() async {
    try {
      final dir = await GameStorage.romDir(widget.libraryId, widget.gameId);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[NativeGamePlayerScreen] Could not drop the game file: $e');
    }
  }

  // Popping the last route finishes the activity, and MainActivity.onDestroy
  // then kills the process, so an empty stack goes home instead.
  void _leave() {
    if (!mounted) return;
    _gone = true;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Destinations.home);
    }
  }

  // Leaves the loading or error screen without the save-on-exit that a running
  // game does. Guarded the same way as _exit(): reachable both from the menu
  // and from the system back gesture, and a second invocation (or a prior
  // _setFatalError that already stopped the session) must not stop() again.
  void _backOut() {
    if (_exiting) return;
    _exiting = true;
    if (!_sessionStopped) {
      _sessionStopped = true;
      unawaited(_player.stop());
    }
    unawaited(_restoreSystemUi());
    _leave();
  }

  // Phones and tablets play full screen in the orientation the user picked.
  // TV and desktop are left alone.
  void _enterImmersive() {
    GamePlaybackSystemUi.enter(
      this,
      immersive: usesOnScreenControls,
      orientations: usesOnScreenControls
          ? deviceOrientationsFor(_orientation)
          : null,
    );
  }

  void _cycleOrientation() =>
      setState(() => _orientation = cycleGamePlaybackOrientation(_orientation));

  Future<void> _restoreSystemUi() =>
      GamePlaybackSystemUi.restore(this, immersive: usesOnScreenControls);

  @override
  Widget build(BuildContext context) {
    Widget scaffold = _buildScaffold(context);
    // Keyboard-driven platforms only, deliberately. Putting this on Android as
    // well briefly looked like the way to catch a USB keyboard's Escape, but it
    // inserts the framework's key pipeline in front of every gameplay key that
    // falls through from the native router -- and each of those then waits on a
    // platform -> Dart -> platform round trip before Android considers the
    // event handled, which shows up as input lag. Android catches Escape in
    // NativePadInput instead, alongside Menu, and never involves Flutter.
    if (usesKeyboardInput) {
      scaffold = Focus(
        focusNode: _keyboardFocus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: scaffold,
      );
    }
    // Back never exits directly while a game runs: it walks out of settings and
    // the overlay first, then opens the overlay, whose Exit action saves before
    // popping. The loading and error screens pop normally.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_textureId == null || _error != null) {
          _backOut();
        } else {
          _toggleOverlay();
        }
      },
      child: scaffold,
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    // Upright phones pin the picture to the top and put the pad under it, and
    // everything else keeps the centred picture.
    final padBelow = usesOnScreenControls && size.height > size.width;
    final pictureRect = gamePictureRect(
      size,
      safe,
      _aspect,
      portrait: padBelow,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_textureId != null)
            Positioned.fromRect(
              rect: pictureRect,
              // The core renders at its native resolution (a few hundred
              // pixels per side) and this texture is stretched to the whole
              // display. Texture defaults to FilterQuality.low, whose 2x2
              // bilinear tap turns every source pixel into a gradient at the
              // 4-8x magnification a TV asks for, which is why native cores
              // looked soft next to EmulatorJS. Point sampling keeps the
              // pixel art crisp. Scaling is still non-integer here, so
              // pixels land on uneven widths, and an integer prescale in the
              // host removes that separately.
              // Les consoles 3D sont lissées (bilinéaire) : leurs polygones
              // en escalier y gagnent, et c'est la puce graphique qui le fait.
              child: Texture(
                textureId: _textureId!,
                filterQuality: smoothGameDisplay(widget.core)
                    ? FilterQuality.low
                    : FilterQuality.none,
              ),
            ),
          if (_textureId == null && _error == null)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 20),
                  Text(_status, style: const TextStyle(color: Colors.white70)),
                  if (_progress != null) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: 320,
                      child: LinearProgressIndicator(value: _progress),
                    ),
                  ],
                ],
              ),
            ),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(48),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 24),
                    ),
                    if (_errorDetail != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _errorDetail!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 16,
                        ),
                      ),
                    ],
                    // TODO: Localize this.
                    if (_coreOptionsAvailable == true) ...[
                      const SizedBox(height: 16),
                      const Text(
                        'Les réglages de l\'émulateur sont accessibles ci-dessous. Tu peux les remettre '
                        'par défaut ou les changer pour corriger le problème (par exemple le réglage RDP Plugin).',
                        textAlign: TextAlign.center,
                        style: _errorAdviceStyle,
                      ),
                    ] else if (_coreOptionsAvailable == false) ...[
                      const SizedBox(height: 16),
                      Text(
                        _hasOtherPlayer
                            ? 'Les réglages de cet émulateur ne peuvent pas être changés sur cet '
                                'appareil. Ouvre la fiche du jeu et '
                                'choisis « EmulatorJS (WebView) ».'
                            : 'Les réglages de cet émulateur ne peuvent pas être changés sur cet '
                                'appareil, et ce jeu n\'a pas d\'autre lecteur '
                                'ici.',
                        textAlign: TextAlign.center,
                        style: _errorAdviceStyle,
                      ),
                    ] else if (_engineAtFault && _hasOtherPlayer) ...[
                      // Still unanswered: the probe is running, or it never
                      // ran because the core is missing rather than failing
                      // to load.
                      const SizedBox(height: 16),
                      const Text(
                        'Si ça continue d\'échouer, ouvre la fiche du jeu et '
                        'choisis « EmulatorJS (WebView) ».',
                        textAlign: TextAlign.center,
                        style: _errorAdviceStyle,
                      ),
                    ],
                    if (_canRetry || _coreOptionsAvailable == true)
                      Padding(
                        key: const ValueKey('error-actions'),
                        padding: const EdgeInsets.only(top: 28),
                        child: Wrap(
                          spacing: 16,
                          alignment: WrapAlignment.center,
                          children: [
                            if (_coreOptionsAvailable == true)
                              FilledButton.icon(
                                onPressed: _openCoreSettings,
                                icon: const Icon(Icons.tune),
                                label: const Text('Réglages de l\'émulateur'),
                              ),
                            if (_canRetry)
                              OutlinedButton.icon(
                                key: const ValueKey('error-retry'),
                                focusNode: _retryFocus,
                                onPressed: () => unawaited(_retry()),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Réessayer'),
                              ),
                          ],
                        ),
                      ),
                    // Settings only reach a core that needs a different
                    // renderer, so content this core will never run still
                    // needs the fallback.
                    if (_coreOptionsAvailable == true && _hasOtherPlayer) ...[
                      const SizedBox(height: 20),
                      const Text(
                        'Si ça ne suffit pas, ouvre la fiche du jeu '
                        'et choisis « EmulatorJS (WebView) ».',
                        textAlign: TextAlign.center,
                        style: _errorAdviceStyle,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (_textureId != null &&
              _controllers == 0 &&
              _phonePadPorts.isEmpty &&
              !_overlayOpen &&
              !usesKeyboardInput &&
              !usesOnScreenControls)
            Container(
              color: Colors.black87,
              alignment: Alignment.center,
              child: const Text(
                'Connecte une manette Bluetooth pour jouer.',
                style: TextStyle(color: Colors.white, fontSize: 26),
              ),
            ),
          if (_textureId == null || _error != null)
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  iconSize: 32,
                  onPressed: _backOut,
                ),
              ),
            ),
          if (_inputNotice != null && _error == null)
            Positioned(
              left: 24,
              right: 24,
              top: padBelow ? pictureRect.bottom + 60 : null,
              bottom: padBelow ? null : 88,
              // Purely informational, so it never takes a press meant for the
              // on-screen pad underneath it.
              child: IgnorePointer(
                child: SafeArea(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _inputNotice!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                ),
              ),
            ),
          if (_netplayStatus != null && _error == null && !_netplayEndHidden)
            _buildNetplayBadge(pictureRect),
          if (_textureId != null && !_overlayOpen && usesOnScreenControls)
            TouchGamepad(
              core: widget.core,
              size: size,
              safe: safe,
              pictureRect: pictureRect,
              portrait: padBelow,
              inputDescriptors: _inputDescriptors,
              analogPorts: _analogPorts,
              padType: _touchPadType,
              onMask: _onTouchMask,
              onSticks: _onTouchSticks,
              onPointer: _onTouchPointer,
              onMenu: _toggleOverlay,
            ),
          if (_textureId != null &&
              !_overlayOpen &&
              !usesOnScreenControls &&
              PlatformDetection.isDesktop)
            Positioned(
              top: 8,
              right: 8,
              child: SafeArea(
                child: IconButton(
                  icon: const Icon(Icons.menu, color: Colors.white54, size: 30),
                  onPressed: _toggleOverlay,
                ),
              ),
            ),
          if (_startHeld && !_overlayOpen)
            _buildHoldIndicator(top: padBelow ? pictureRect.bottom + 8 : null),
          if (_overlayOpen) _buildOverlay(),
          // Par-dessus le menu : une sauvegarde du jeu qui n'a pas pu s'écrire se
          // découvre à la pause, donc en l'ouvrant, et souvent pour quitter.
          if (_coreMessage != null && _error == null)
            Positioned(
              left: 24,
              right: 24,
              top: padBelow ? pictureRect.bottom + 8 : null,
              bottom: padBelow ? null : 24,
              // Purely informational, so it never takes a press meant for the
              // on-screen pad underneath it.
              child: IgnorePointer(
                child: SafeArea(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _coreMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                ),
              ),
            ),
          if (_phonePads != null && _phonePadCardVisible && _error == null)
            Positioned(
              top: 16,
              right: 16,
              child: SafeArea(
                child: PhonePadCard(
                  link: _phonePadLink,
                  ports: _phonePadPorts,
                  error: _phonePadError,
                  visited: _phonePadVisited,
                ),
              ),
            ),
          if (_savingForExit) _buildSavingIndicator(),
        ],
      ),
    );
  }

  Widget _buildSavingIndicator() {
    // Also absorbs taps so the menu underneath can't be used mid-save.
    return Positioned.fill(
      child: AbsorbPointer(
        child: ColoredBox(
          color: Colors.black54,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 20),
                Text(
                  _exiting ? 'Fermeture du jeu…' : 'Sauvegarde…',
                  style: const TextStyle(color: Colors.white, fontSize: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHoldIndicator({double? top}) {
    return Positioned(
      left: 0,
      right: 0,
      top: top,
      bottom: top == null ? 40 : null,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: _startHoldDuration,
                  builder: (_, value, _) => CircularProgressIndicator(
                    value: value,
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                AppLocalizations.of(context).gameHoldToOpenMenu,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOverlay() {
    final l10n = AppLocalizations.of(context);
    final showBack = _settingsOpen || _pickerOpen || _controllerMappingOpen;
    final String title;
    if (_confirmingControllerMappingExit) {
      title = 'Joueur 1 indisponible';
    } else if (_controllerMappingOpen) {
      title = 'Touches de la manette';
    } else if (_pickerOpen) {
      title = _options[_pickerOption!].label;
    } else if (_settingsOpen) {
      title = l10n.gameEmulatorSettings;
    } else {
      title = widget.gameName ?? l10n.gamePaused;
    }

    // The scrim steps back one level on tap, and the panel absorbs taps so only
    // its rows act.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleOverlay,
      child: Container(
        color: Colors.black.withValues(alpha: 0.72),
        alignment: Alignment.center,
        child: GestureDetector(
          onTap: () {},
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: MediaQuery.sizeOf(context).height * 0.82,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 24),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(
                      children: [
                        if (showBack)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _overlayBack,
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: Icon(
                                  Icons.arrow_back,
                                  color: Colors.white,
                                  size: 28,
                                ),
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _buildOverlayBody(l10n),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String get _exitQuestion {
    if (_isArena) return 'Le match est fini ? VJOD te demandera qui a gagné.';
    if (_leavesSaveAlone) {
      return 'Tu joues la partie de ton ami : ta sauvegarde à toi ne change pas.';
    }
    if (_unreadSave.unread) {
      return 'Ta sauvegarde d\'avant n\'a pas été reprise. '
          '« Quitter sans sauvegarder » la laisse comme elle est.';
    }
    return 'Quitter ce jeu ? Sans sauvegarder, la progression depuis la '
        'dernière sauvegarde est perdue.';
  }

  Widget _buildOverlayBody(AppLocalizations l10n) {
    if (_mappingTakesButtons) {
      return NativeControllerMappingScreen(
        key: _controllerMappingKey,
        devices: _controllerDevices,
        mappings: _controllerMappings,
        onMappingChanged: _updateControllerMapping,
        coreId: libretroCoreId(widget.core) ?? '',
        controllerTypesByPort: _controllerTypesByPort,
        onControllerTypeChanged: _updateControllerType,
        onCopyMapping: _copyControllerMapping,
        assignments: _controllerAssignments,
        inputDescriptors: _inputDescriptors,
        gameId: widget.gameId,
        onAssignmentChanged: PlatformDetection.isAndroid
            ? _onControllerAssignmentsChanged
            : null,
        onClose: () => unawaited(_requestControllerMappingClose()),
      );
    }
    if (_pickerOpen) {
      final opt = _options[_pickerOption!];
      return Flexible(
        child: ListView.builder(
          key: const ValueKey('picker'),
          controller: _pickerScroll,
          shrinkWrap: true,
          itemExtent: _rowExtent,
          itemCount: opt.choices.length,
          itemBuilder: (context, i) => _overlayRow(
            opt.choices[i],
            i == _pickerSelected,
            () {
              setState(() => _pickerSelected = i);
              _applyPicker();
            },
            trailing: opt.choices[i] == opt.current ? Icons.check : null,
          ),
        ),
      );
    }
    if (_settingsOpen) {
      if (_options.isEmpty) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            l10n.gameNoCoreOptions,
            style: const TextStyle(color: Colors.white54, fontSize: 20),
          ),
        );
      }
      return Flexible(
        child: ListView.builder(
          key: const ValueKey('settings'),
          controller: _settingsScroll,
          shrinkWrap: true,
          itemExtent: _rowExtent,
          itemCount: _options.length,
          itemBuilder: (context, i) => _overlayRow(
            '${_options[i].label}:  ${_options[i].current}',
            i == _settingsSelected,
            () {
              setState(() => _settingsSelected = i);
              _openPicker(i);
            },
          ),
        ),
      );
    }
    final actions = _actions();
    return Flexible(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_confirmingExit)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                _exitQuestion,
                style: const TextStyle(color: Colors.white70, fontSize: 18),
              ),
            ),
          if (_choosingSave &&
              !_confirmingExit &&
              !_confirmingControllerMappingExit)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                _pileNews == GamePileNews.unknown
                    ? 'Ce jeu a sa propre sauvegarde sur cet appareil, et VJOD '
                          'ne sait pas si elle est plus récente que la sienne. '
                          'Laquelle veux-tu reprendre ? Celle de VJOD remplace '
                          'celle du jeu.'
                    : 'Ce jeu a sa propre sauvegarde, et elle a changé depuis '
                          'ta sauvegarde VJOD. Laquelle veux-tu reprendre ? '
                          'Celle de VJOD remplace celle du jeu.',
                style: const TextStyle(color: Colors.white70, fontSize: 18),
              ),
            ),
          if (_loadToConfirm != null)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                'Ta sauvegarde faite dans le jeu est peut-être plus récente. '
                'Charger celle de VJOD l\'efface.',
                style: TextStyle(color: Colors.white70, fontSize: 18),
              ),
            ),
          if (_confirmingControllerMappingExit)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                _controllerMappingExitWarning,
                style: const TextStyle(color: Colors.white70, fontSize: 18),
              ),
            ),
          Flexible(
            child: ListView.builder(
              key: const ValueKey('actions'),
              controller: _overlayScroll,
              shrinkWrap: true,
              itemExtent: _rowExtent,
              itemCount: actions.length,
              itemBuilder: (context, i) =>
                  _overlayRow(actions[i].label, i == _selected, () {
                    setState(() => _selected = i);
                    actions[i].onSelect();
                  }, danger: actions[i].danger),
            ),
          ),
        ],
      ),
    );
  }

  Widget _overlayRow(
    String label,
    bool selected,
    VoidCallback onTap, {
    IconData? trailing,
    bool danger = false,
  }) {
    // Selected rows invert to a white fill, so the warning tint only applies
    // when unselected; on the highlight it would be unreadable.
    final labelColor = selected
        ? Colors.black
        : (danger ? const Color(0xFFFF8A80) : Colors.white);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: labelColor, fontSize: 22),
              ),
            ),
            if (trailing != null)
              Icon(
                trailing,
                size: 22,
                color: selected ? Colors.black : Colors.white,
              ),
          ],
        ),
      ),
    );
  }
}

class _OverlayAction {
  const _OverlayAction(this.label, this.onSelect, {this.danger = false});
  final String label;
  final VoidCallback onSelect;

  /// Marks an action that ends the session, so the row can read as the
  /// consequential one rather than looking like every other menu entry.
  final bool danger;
}
