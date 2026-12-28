// Le décalage des sous-titres, commun au lecteur du serveur et à celui de
// l'IPTV : par dixième, par seconde ou par dix secondes, ou d'un coup sur la
// réplique qu'on entend.
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../l10n/app_localizations.dart';
import '../overlay_sheet.dart';
import '../track_selector_dialog.dart';
import 'subtitle_line_picker.dart';

/// « +60,0 s », ou « Aucun ».
String formatSubtitleDelay(double seconds, AppLocalizations l10n) =>
    seconds == 0 ? l10n.none : '${seconds > 0 ? '+' : ''}${seconds.toStringAsFixed(1).replaceAll('.', ',')} s';

/// Une barre fine en bas, sans assombrir l'image : l'effet se voit tout de suite.
Future<void> showSubtitleDelayBar(
  BuildContext context, {
  required double initialDelay,
  double? minDelay,
  double? maxDelay,
  SubtitleLineSource? lines,
  bool useRootNavigator = true,
  required ValueChanged<double> onDelayChanged,
}) => showFocusRestoringDialog<void>(
  context: context,
  useRootNavigator: useRootNavigator,
  barrierColor: Colors.transparent,
  builder: (_) => Dialog(
    alignment: Alignment.bottomCenter,
    insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    backgroundColor: Colors.transparent,
    child: playerDialogPanel(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SubtitleDelayBar(
        initialDelay: initialDelay,
        minDelay: minDelay,
        maxDelay: maxDelay,
        lines: lines,
        useRootNavigator: useRootNavigator,
        onDelayChanged: onDelayChanged,
      ),
    ),
  ),
);

class SubtitleDelayBar extends StatefulWidget {
  final double initialDelay;
  final double? minDelay;
  final double? maxDelay;
  final SubtitleLineSource? lines;
  final bool useRootNavigator;
  final ValueChanged<double> onDelayChanged;

  const SubtitleDelayBar({
    super.key,
    required this.initialDelay,
    this.minDelay,
    this.maxDelay,
    this.lines,
    this.useRootNavigator = true,
    required this.onDelayChanged,
  });

  @override
  State<SubtitleDelayBar> createState() => _SubtitleDelayBarState();
}

class _SubtitleDelayBarState extends State<SubtitleDelayBar> {
  static const _steps = [-10.0, -1.0, -0.1, 0.1, 1.0, 10.0];
  late double _delay = widget.initialDelay;
  bool _loading = false;
  String? _note;

  void _set(double delay) {
    var next = (delay * 10).roundToDouble() / 10;
    final min = widget.minDelay, max = widget.maxDelay;
    if (min != null && next < min) next = min;
    if (max != null && next > max) next = max;
    // Un décalage rogné sans rien dire passerait pour un calage raté.
    final short = (next - delay).abs() > 0.05;
    setState(() {
      _note = short
          ? 'Ce sous-titre ne se décale pas de plus de ${(delay < 0 ? min : max)!.abs().round()} s : essaies-en un autre, ou télécharges-en un.'
          : null;
    });
    if (next == _delay) return;
    setState(() => _delay = next);
    widget.onDelayChanged(next);
  }

  Future<void> _pickLine(SubtitleLineSource source) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _note = null;
    });
    final cues = await source.load();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (cues == null) _note = 'Le serveur n\'a pas donné les répliques : sers-toi des boutons.';
    });
    // Refermée pendant l'attente : rien ne s'ouvre par-dessus le film.
    if (cues == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    bool gone() => !(source.stillPlaying?.call() ?? true);
    if (gone()) return Navigator.of(context).pop();
    final delay = await pickSubtitleLine(
      context,
      cues: cues,
      position: source.position,
      delay: _delay,
      useRootNavigator: widget.useRootNavigator,
    );
    if (delay == null || !mounted) return;
    if (gone()) return Navigator.of(context).pop();
    _set(delay);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lines = widget.lines;
    final border = OutlinedButton.styleFrom(
      side: ThemeRegistry.active.borders.chipBorder,
      foregroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 12),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.subtitleDelay,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: AppTypography.fontSizeSm,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                formatSubtitleDelay(_delay, l10n),
                style: TextStyle(
                  color: AppColorScheme.accent,
                  fontSize: AppTypography.fontSizeSm,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (final step in _steps)
                Expanded(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 44),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () => _set(_delay + step),
                    child: FittedBox(
                      child: Text(
                        '${step > 0 ? '+' : '−'}${step.abs() < 1 ? '0,1' : step.abs().round()} s',
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_note case final note?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                note,
                style: const TextStyle(color: Colors.white70, fontSize: AppTypography.fontSizeXs),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            children: [
              if (lines != null)
                OutlinedButton(
                  autofocus: true,
                  style: border,
                  onPressed: () => _pickLine(lines),
                  child: Text(_loading ? 'Recherche des répliques…' : 'Caler sur une réplique'),
                ),
              OutlinedButton(
                autofocus: lines == null,
                style: border,
                onPressed: () => _set(0),
                child: Text(l10n.reset),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
