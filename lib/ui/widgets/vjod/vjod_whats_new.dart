// Once after VJOD updates itself: « VJOD 4.1 : ce qui change », from the
// list kept in vjod_changes.dart. The update installs on its own, so this is
// where the household learns what it brought.
import 'package:flutter/material.dart';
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
    builder: (ctx) => Padding(
      // The dialog leaves the sides to what it shows.
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Takes only the room the OK button leaves, so the button stays on
          // screen however many versions are listed.
          Flexible(
            child: SingleChildScrollView(
              key: vjodWhatsNewListKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final release in releases) ...[
                    if (releases.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 6),
                        child: Text('VJOD ${release.version}', style: Theme.of(ctx).textTheme.titleSmall),
                      ),
                    for (final change in release.changes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('• $change', style: Theme.of(ctx).textTheme.bodyMedium),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              key: vjodWhatsNewOkKey,
              autofocus: true,
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The « ce qui change » dialog's list and OK button, found by the tests.
const vjodWhatsNewListKey = Key('vjod-whats-new-list');
const vjodWhatsNewOkKey = Key('vjod-whats-new-ok');
