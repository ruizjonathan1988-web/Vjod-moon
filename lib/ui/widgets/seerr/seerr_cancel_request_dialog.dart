import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/seerr/seerr_error.dart';
import '../../../data/viewmodels/seerr_discover_view_model.dart';
import '../../../data/viewmodels/seerr_media_detail_view_model.dart';
import '../../../l10n/app_localizations.dart';
import '../adaptive/adaptive_dialog.dart';
import '../floating_notification.dart';
import '../overlay_sheet.dart';

/// Confirms taking back the open requests on one quality track, then cancels
/// them.
///
/// Does nothing when the track has no request this viewer may cancel, so
/// callers can offer it without checking first.
Future<void> showSeerrCancelRequestDialog({
  required BuildContext context,
  required SeerrMediaDetailViewModel vm,
  required bool is4k,
}) async {
  final state = vm.state;
  final active = state.quality(is4k: is4k).cancelableRequests;
  if (active.isEmpty) return;

  final l10n = AppLocalizations.of(context);
  final title = state.displayTitle;
  final count = active.length;
  final message = count == 1
      ? l10n.cancelRequestForTitle(title)
      : l10n.cancelCountRequestsForTitle(count, title);
  final cancelLabel = is4k ? l10n.cancelRequest4k : l10n.cancelRequest;

  await showFocusRestoringDialog(
    context: context,
    builder: (ctx) => AlertDialog.adaptive(
      backgroundColor: const Color(0xFF1A1A2E),
      title: Text(cancelLabel, style: const TextStyle(color: Colors.white)),
      content: Text(message, style: const TextStyle(color: Colors.white70)),
      actions: [
        adaptiveDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text(l10n.keep),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(ctx);
            _cancel(context, vm, active);
          },
          style: TextButton.styleFrom(foregroundColor: Colors.red[300]),
          child: Text(cancelLabel),
        ),
      ],
    ),
  );
}

/// Says how taking a request back went. [announceSuccess] is for a cancel that
/// changes nothing else on screen.
void showSeerrCancelOutcome(
  BuildContext context,
  SeerrMediaDetailViewModel vm,
  SeerrCancelOutcome outcome, {
  bool announceSuccess = true,
}) {
  final l10n = AppLocalizations.of(context);
  switch (outcome) {
    case SeerrCancelOutcome.cancelled:
      if (!announceSuccess) return;
      FloatingNotification.show(
        context,
        l10n.requestUndone,
        '',
        null,
        icon: Icons.undo_rounded,
      );
    case SeerrCancelOutcome.downloadMayContinue:
      FloatingNotification.show(
        context,
        l10n.requestUndone,
        'Le téléchargement n’a peut-être pas été arrêté : il peut continuer.',
        null,
        icon: Icons.warning_amber_rounded,
      );
    case SeerrCancelOutcome.otherVersionStillWanted:
      FloatingNotification.show(
        context,
        l10n.requestUndone,
        'L’autre version est encore demandée : ce que les deux ont en commun n’a pas été arrêté et peut continuer.',
        null,
        icon: Icons.warning_amber_rounded,
      );
    case SeerrCancelOutcome.partlyCancelled:
      FloatingNotification.show(
        context,
        'Annulation incomplète',
        'Une partie seulement des demandes a été annulée. Réessaie pour le reste.',
        null,
        icon: Icons.warning_amber_rounded,
      );
    case SeerrCancelOutcome.failed:
      FloatingNotification.show(
        context,
        'La demande n’a pas été annulée',
        vm.state.requestErrorKind == SeerrRequestErrorKind.permission
            ? 'Seerr ne t’autorise pas à l’annuler.'
            : 'Seerr n’a pas accepté ou n’a pas répondu. Réessaie dans un moment.',
        null,
        icon: Icons.error_outline_rounded,
      );
  }
}

Future<void> _cancel(
  BuildContext context,
  SeerrMediaDetailViewModel vm,
  List<SeerrRequest> requests,
) async {
  final outcome = await vm.cancelRequests(requests.map((r) => r.id).toList());
  // The page's own button changes once the request is gone.
  if (context.mounted) {
    showSeerrCancelOutcome(context, vm, outcome, announceSuccess: false);
  }
  if (outcome == SeerrCancelOutcome.failed) return;

  // Discover caches the rows that still list this request, so drop them before
  // the viewer lands back on one.
  // Registered is not ready: an async singleton still being built throws when
  // read (« not ready yet », VJOD 4.12), and then there is nothing to refresh.
  final getIt = GetIt.instance;
  if (getIt.isRegistered<SeerrDiscoverViewModel>() &&
      getIt.isReadySync<SeerrDiscoverViewModel>()) {
    getIt<SeerrDiscoverViewModel>().refresh();
  }
}
