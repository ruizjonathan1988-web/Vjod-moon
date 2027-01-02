import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Les épisodes d'une saison, sur une ligne qui s'ouvre sur l'épisode où on en
/// est ([start]) : il est en vue dès l'arrivée, et la télécommande s'y pose en
/// descendant. Ensuite la ligne retient l'épisode quitté.
class VjodEpisodeRow extends StatefulWidget {
  const VjodEpisodeRow({super.key, required this.start, required this.children});

  final int start;
  final List<Widget> children;

  @override
  State<VjodEpisodeRow> createState() => _VjodEpisodeRowState();
}

class _VjodEpisodeRowState extends State<VjodEpisodeRow> {
  final _scroll = ScrollController();
  final _slots = <FocusNode>[];

  /// L'épisode où la télécommande était, tant que [VjodEpisodeRow.start] ne
  /// change pas.
  int? _last;
  bool _inside = false;

  /// Là où la ligne s'est mise d'elle-même : ailleurs, quelqu'un l'a fait
  /// défiler, et elle ne bouge plus sous son doigt.
  double _placedAt = 0;

  @override
  void initState() {
    super.initState();
    _placeSoon();
  }

  @override
  void didUpdateWidget(VjodEpisodeRow old) {
    super.didUpdateWidget(old);
    // « À suivre » arrive souvent après les épisodes, et avance au retour du
    // lecteur.
    if (old.start != widget.start) {
      _last = null;
      if (!_inside) _placeSoon();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final slot in _slots) {
      slot.dispose();
    }
    super.dispose();
  }

  void _placeSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _inside || !_scroll.hasClients) return;
      if ((_scroll.offset - _placedAt).abs() > 1) return;
      final item = _contextOf(widget.start)?.findRenderObject();
      if (item == null) return;
      // Cette ligne seulement : la page, elle, ne descend pas toute seule.
      // L'épisode d'avant reste en vue, pour montrer que la ligne a un début.
      final before = _contextOf(widget.start - 1)?.size?.width ?? 0;
      final to = RenderAbstractViewport.of(item).getOffsetToReveal(item, 0).offset - before;
      final position = _scroll.position;
      _placedAt = to.clamp(position.minScrollExtent, position.maxScrollExtent);
      _scroll.jumpTo(_placedAt);
    });
  }

  BuildContext? _contextOf(int i) =>
      i < 0 || i >= widget.children.length ? null : _slots[i].context;

  void _onFocus(bool inside) {
    final entering = inside && !_inside;
    _inside = inside;
    if (!entering) return;
    final wanted = _last ?? widget.start;
    if (wanted >= widget.children.length || _slots[wanted].hasFocus) return;
    final node = _slots[wanted].traversalDescendants.firstOrNull;
    if (node == null) return;
    node.requestFocus();
    // Flutter n'amène à l'écran que ce que ses flèches ont choisi lui-même.
    final target = node.context;
    if (target != null) {
      Scrollable.ensureVisible(target, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(target, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }
  }

  @override
  Widget build(BuildContext context) {
    while (_slots.length < widget.children.length) {
      _slots.add(FocusNode(debugLabel: 'vjodEpisode${_slots.length + 1}', canRequestFocus: false, skipTraversal: true));
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, child) in widget.children.indexed)
              Focus(
                focusNode: _slots[i],
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (f) {
                  if (f && _inside) _last = i;
                },
                child: child,
              ),
          ],
        ),
      ),
    );
  }
}
