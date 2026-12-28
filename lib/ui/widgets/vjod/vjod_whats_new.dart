// Once after VJOD updates itself: « VJOD 4.1 : ce qui change », from the
// list kept in vjod_changes.dart. The update installs on its own, so this is
// where the household learns what it brought.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../util/vjod_build.dart';
import '../../../util/vjod_changes.dart';
import '../../../util/vjod_text.dart';
import '../track_selector_dialog.dart';

const _seenKey = 'vjod_seen_version';

/// Shows the new version's changes once, the first time home opens on it.
Future<void> maybeShowVjodWhatsNew(BuildContext context) async {
  final SharedPreferences prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    return;
  }
  const current = VjodBuild.version;
  final seen = prefs.getString(_seenKey);
  if (seen == current) return;
  await prefs.setString(_seenKey, current);
  // Every version since the one this device showed last (5.0 on a 4.12 lists
  // them all), newest first.
  final releases = vjodReleasesSince(seen, current).where((r) => r.changes.isNotEmpty).toList();
  if (releases.isEmpty || !context.mounted) return;
  await showStyledPlayerDialog<void>(
    context,
    title: vjodText(
      context,
      fr: 'VJOD $current : ce qui change',
      en: 'VJOD $current: what’s new',
      ru: 'VJOD $current: что нового',
      zh: 'VJOD $current 新功能',
    ),
    builder: (ctx) => _WhatsNew(releases: releases),
  );
}

/// The « ce qui change » dialog's list and OK button, found by the tests.
const vjodWhatsNewListKey = Key('vjod-whats-new-list');
const vjodWhatsNewOkKey = Key('vjod-whats-new-ok');

class _WhatsNew extends StatefulWidget {
  final List<VjodRelease> releases;

  const _WhatsNew({required this.releases});

  @override
  State<_WhatsNew> createState() => _WhatsNewState();
}

class _WhatsNewState extends State<_WhatsNew> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The remote stays on OK, the only button: up and down read the list,
  /// which nothing else could scroll without a finger or a mouse.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!down && event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final position = _scroll.position;
    // Half a screen, so the line being read is still there.
    final step = position.viewportDimension / 2;
    final target = (position.pixels + (down ? step : -step)).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != position.pixels) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final releases = widget.releases;
    final text = Theme.of(context).textTheme;
    return Padding(
      // The dialog leaves the sides to what it shows.
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Takes only the room the OK button leaves, so the button stays on
          // screen however many versions are listed.
          Flexible(
            // Always drawn when there is more to read: from the sofa nothing
            // else says so.
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              // On a computer the app would add a second bar over this one.
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: SingleChildScrollView(
                  key: vjodWhatsNewListKey,
                  controller: _scroll,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final release in releases) ...[
                          if (releases.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 6),
                              child: Text(
                                'VJOD ${release.version}',
                                style: text.titleSmall,
                              ),
                            ),
                          for (final change in release.changes)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text('• $change', style: text.bodyMedium),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onKey,
              child: FilledButton(
                key: vjodWhatsNewOkKey,
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('OK'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
