import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/key_event_utils.dart';
import 'vjod_widgets.dart';

/// Une façon de regarder le titre (serveur, IPTV) ou une demande possible.
class VjodSource {
  final String label;
  final Color color;

  /// La version qui sera lue par le bouton principal.
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const VjodSource({
    required this.label,
    required this.color,
    required this.onTap,
    this.selected = false,
    this.onLongPress,
  });
}

/// Le volet « Sources & langues » de la fiche : ce qui se lit tout de suite,
/// puis ce qui manque et se demande. À droite de la fiche sur la télé, dans
/// une fenêtre ailleurs.
class VjodSourcesPanel extends StatefulWidget {
  final List<VjodSource> ready;
  final List<VjodSource> asks;

  /// Le titre des demandes : « Demander une version manquante »…
  final String askTitle;
  final double scale;

  /// Le premier choix, pour y entrer depuis les boutons de la fiche.
  final FocusNode? firstFocus;

  /// Fermer le volet. Null dans une fenêtre, qui a sa propre fermeture.
  final VoidCallback? onClose;

  /// Quitter le volet par la gauche, le haut ou le bas.
  final VoidCallback? onLeft;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final bool framed;

  const VjodSourcesPanel({
    super.key,
    required this.ready,
    required this.asks,
    required this.askTitle,
    this.scale = 1,
    this.firstFocus,
    this.onClose,
    this.onLeft,
    this.onUp,
    this.onDown,
    this.framed = true,
  });

  @override
  State<VjodSourcesPanel> createState() => _VjodSourcesPanelState();
}

class _VjodSourcesPanelState extends State<VjodSourcesPanel> {
  final List<FocusNode> _own = [];
  final FocusNode _close = FocusNode(debugLabel: 'vjodSourcesClose');

  /// Un par choix : l'appui long de la télécommande ouvre les options.
  final Map<int, LongPressSelectKeyHandler> _holds = {};

  int get _count => widget.ready.length + widget.asks.length;

  FocusNode _node(int i) {
    if (i == 0 && widget.firstFocus != null) return widget.firstFocus!;
    while (_own.length <= i) {
      _own.add(FocusNode(debugLabel: 'vjodSource${_own.length}'));
    }
    return _own[i];
  }

  @override
  void dispose() {
    for (final n in _own) {
      n.dispose();
    }
    for (final h in _holds.values) {
      h.dispose();
    }
    _close.dispose();
    super.dispose();
  }

  /// Le volet tient les flèches : on y monte et descend d'un choix à l'autre,
  /// et on n'en sort que par là où la fiche le dit. [i] vaut -1 sur la croix.
  KeyEventResult _keys(int i, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    KeyEventResult go(VoidCallback? leave) {
      if (leave == null) return KeyEventResult.ignored;
      leave();
      return KeyEventResult.handled;
    }

    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        if (i + 1 < _count) {
          _node(i + 1).requestFocus();
          return KeyEventResult.handled;
        }
        return go(widget.onDown);
      case LogicalKeyboardKey.arrowUp:
        if (i > 0) {
          _node(i - 1).requestFocus();
          return KeyEventResult.handled;
        }
        if (i == 0 && widget.onClose != null) {
          _close.requestFocus();
          return KeyEventResult.handled;
        }
        return go(widget.onUp);
      case LogicalKeyboardKey.arrowLeft:
        return go(widget.onLeft);
      case LogicalKeyboardKey.arrowRight:
        return widget.onLeft == null
            ? KeyEventResult.ignored
            : KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  /// Un choix plus bas que l'écran y remonte, sans bouger ce qui se voit déjà.
  void _reveal(int i) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _node(i).context;
      if (!mounted || at == null || !at.mounted) return;
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(Scrollable.ensureVisible(at, alignmentPolicy: policy));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.scale;
    final heading = TextStyle(
      color: vjodInk,
      fontSize: 18 * u,
      fontWeight: FontWeight.w600,
    );
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onClose != null) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  'Sources & langues',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: vjodDisplay(24 * u, height: 1.2),
                ),
              ),
              VjodFocusable(
                focusNode: _close,
                onTap: widget.onClose,
                onKeyEvent: (_, e) => _keys(-1, e),
                builder: (context, focused) => Semantics(
                  button: true,
                  label: 'Fermer le volet',
                  child: Container(
                    width: 38 * u,
                    height: 38 * u,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: focused ? vjodInk : Colors.transparent,
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 24 * u,
                      color: focused ? vjodPage : vjodInk,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 12 * u),
        ],
        if (widget.ready.isNotEmpty) ...[
          Text('Lecture immédiate', style: heading),
          SizedBox(height: 10 * u),
          for (final (i, s) in widget.ready.indexed) _source(i, s, u),
        ],
        if (widget.ready.isNotEmpty && widget.asks.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 8 * u),
            child: Divider(
              height: 1,
              thickness: 1,
              color: vjodInk.withValues(alpha: 0.2),
            ),
          ),
        if (widget.asks.isNotEmpty) ...[
          Text(widget.askTitle, style: heading),
          SizedBox(height: 10 * u),
          for (final (i, s) in widget.asks.indexed)
            _ask(widget.ready.length + i, s, u),
        ],
      ],
    );
    if (!widget.framed) return column;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xF00D0F15),
        borderRadius: BorderRadius.circular(10 * u),
        border: Border.all(color: vjodInk.withValues(alpha: 0.18)),
      ),
      child: Padding(padding: EdgeInsets.all(18 * u), child: column),
    );
  }

  Widget _tile(int i, VjodSource s, double u, Widget Function(bool focused) child) =>
      Padding(
        padding: EdgeInsets.only(bottom: 10 * u),
        child: GestureDetector(
          onLongPress: s.onLongPress,
          child: VjodFocusable(
            focusNode: _node(i),
            autofocus: i == 0 && !widget.framed,
            onTap: s.onTap,
            onFocusChange: (on) {
              if (on) _reveal(i);
            },
            onKeyEvent: (_, e) {
              final long = s.onLongPress;
              if (long != null && e.logicalKey.isSelectKey) {
                return (_holds[i] ??= LongPressSelectKeyHandler())
                    .handleKeyEvent(e, onTap: s.onTap, onLongPress: long);
              }
              return _keys(i, e);
            },
            builder: (context, focused) => Semantics(
              button: true,
              selected: s.selected,
              child: child(focused),
            ),
          ),
        ),
      );

  Widget _source(int i, VjodSource s, double u) => _tile(
    i,
    s,
    u,
    (focused) => Container(
      constraints: BoxConstraints(minHeight: 46 * u),
      padding: EdgeInsets.symmetric(horizontal: 12 * u, vertical: 8 * u),
      decoration: BoxDecoration(
        color: focused ? vjodInk : Colors.transparent,
        borderRadius: BorderRadius.circular(7 * u),
        border: Border.all(
          width: 2 * u,
          color: s.selected || focused ? vjodInk : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 11 * u,
            height: 11 * u,
            decoration: BoxDecoration(color: s.color, shape: BoxShape.circle),
          ),
          SizedBox(width: 10 * u),
          Expanded(
            child: Text(
              s.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: focused ? vjodPage : vjodInk,
                fontSize: 17 * u,
                fontWeight: focused ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  /// Rouge : le seul bouton de cette couleur, réservé aux demandes.
  Widget _ask(int i, VjodSource s, double u) => _tile(
    i,
    s,
    u,
    (focused) => Container(
      constraints: BoxConstraints(minHeight: 46 * u),
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(horizontal: 12 * u, vertical: 8 * u),
      decoration: BoxDecoration(
        color: focused ? vjodInk : s.color,
        borderRadius: BorderRadius.circular(7 * u),
      ),
      child: Text(
        s.label,
        maxLines: 2,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: focused ? vjodPage : AppColorScheme.onAccent,
          fontSize: 17 * u,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

/// « 28 min », « 1 h 12 » : où l'on s'est arrêté.
String vjodPosition(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h == 0) return '${m < 1 ? 1 : m} min';
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// La lueur d'une rubrique en haut d'une fiche : framboise pour un film,
/// mauve pour une série. Peinte une fois, jamais animée.
class VjodFicheGlow extends StatelessWidget {
  final bool series;
  const VjodFicheGlow({super.key, required this.series});

  static const film = Color(0xFF2A0C18);
  static const serie = Color(0xFF260E22);

  @override
  Widget build(BuildContext context) {
    final c = series ? serie : film;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.1, 0.3],
            colors: [
              c.withValues(alpha: 0.9),
              c.withValues(alpha: 0.7),
              c.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}
