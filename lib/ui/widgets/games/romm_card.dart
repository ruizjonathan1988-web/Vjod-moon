import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../navigation/destinations.dart';
import '../vjod/vjod_widgets.dart';

/// La carte « RomM » en tête de la bibliothèque de jeux : un appui ouvre la
/// bibliothèque RomM. Rien ne s'affiche tant que RomM n'est pas branché.
class RommCard extends StatefulWidget {
  final double scale;
  final FocusNode? focusNode;

  const RommCard({super.key, this.scale = 1, this.focusNode});

  @override
  State<RommCard> createState() => _RommCardState();
}

class _RommCardState extends State<RommCard> {
  RommConfig? _config;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final config = await RommStore.load();
    if (!mounted) return;
    setState(() => _config = RommStore.configured ? config : null);
  }

  void _open() {
    context.push(
      '${Destinations.gamesLibrary(rommLibraryId)}?title=${Uri.encodeQueryComponent('RomM')}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = _config;
    if (config == null) return const SizedBox.shrink();
    final s = widget.scale;
    final host = rommBaseUri(config.address)?.host ?? '';
    return VjodFocusable(
      focusNode: widget.focusNode,
      onTap: _open,
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 14 * s),
        decoration: BoxDecoration(
          color: AppColorScheme.surface,
          borderRadius: BorderRadius.circular(10 * s),
          boxShadow: vjodFocusRing(s, on: focused),
        ),
        child: Row(
          children: [
            Icon(Icons.dns_rounded, color: vjodInk, size: 30 * s),
            SizedBox(width: 14 * s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'RomM',
                    style: TextStyle(
                      color: vjodInk,
                      fontSize: 19 * s,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4 * s),
                  Text(
                    host.isEmpty ? 'Ta bibliothèque de jeux' : host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: vjodInk.withValues(alpha: 0.7),
                      fontSize: 15 * s,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: vjodInk.withValues(alpha: 0.6),
              size: 28 * s,
            ),
          ],
        ),
      ),
    );
  }
}
