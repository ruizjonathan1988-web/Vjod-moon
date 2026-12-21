// Les sous-titres téléchargés par Ma TV, dessinés par-dessus l'image du
// lecteur IPTV (voir iptv_subtitles.dart).
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../../data/services/vjod/iptv_subtitles.dart';

class VjodSubtitleLayer extends StatefulWidget {
  final SubtitleCues cues;

  /// Où en est la lecture, lu dix fois par seconde.
  final Duration Function() position;

  /// En secondes ; positif : le texte vient plus tard.
  final double delay;

  /// Autour de la taille normale.
  final double scale;
  final bool raised;

  /// Place gardée en bas, au-dessus des commandes du lecteur.
  final double clearance;

  const VjodSubtitleLayer({
    super.key,
    required this.cues,
    required this.position,
    this.delay = 0,
    this.scale = 1,
    this.raised = false,
    this.clearance = 0,
  });

  @override
  State<VjodSubtitleLayer> createState() => _VjodSubtitleLayerState();
}

class _VjodSubtitleLayerState extends State<VjodSubtitleLayer> {
  late final Timer _tick;
  String _text = '';

  String _now() => widget.cues.textAt(widget.position() - Duration(milliseconds: (widget.delay * 1000).round()));

  @override
  void initState() {
    super.initState();
    _text = _now();
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final text = _now();
      if (text != _text) setState(() => _text = text);
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_text.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          // Calé sur l'image, pas sur l'écran : un téléphone tenu droit a de
          // grandes bandes noires, une petite fenêtre a un petit texte.
          final picture = min(box.maxHeight, box.maxWidth * 9 / 16);
          final bottom = (box.maxHeight - picture) / 2 + picture * (widget.raised ? 0.18 : 0.05);
          return Padding(
            padding: EdgeInsets.fromLTRB(box.maxWidth * 0.05, 0, box.maxWidth * 0.05, max(bottom, widget.clearance)),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Text(
                _text,
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: max(9, picture * 0.052 * widget.scale),
                  height: 1.3,
                  color: Colors.white,
                  backgroundColor: const Color(0x99000000),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
