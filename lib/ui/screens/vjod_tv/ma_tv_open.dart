// Ouvrir une chaîne depuis une page qui n'en connaît que le numéro (une carte
// de l'Accueil), et dire pourquoi rien ne s'ouvre quand Ma TV se tait : une
// carte muette se presse dix fois.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/provider_catalog_refresher.dart';
import '../../../data/services/vjod/web_iptv.dart';
import '../../widgets/floating_notification.dart';
import 'ma_tv_player_screen.dart';
import 'ma_tv_widgets.dart';

/// Ma TV n'a pas répondu, en mots simples (dans un navigateur, parfois parce
/// qu'il bloque son adresse).
String maTvSilentText() =>
    (kIsWeb ? webCatalogBlockedReason(ProviderCatalogRefresher.webMaTvAddress.value) : null) ??
    'Ma TV ne répond pas, réessaie dans un instant.';

/// Une chaîne ou un titre de Ma TV ne s'est pas ouvert.
void sayMaTvSilent(BuildContext context) => FloatingNotification.show(
  context,
  'Ma TV',
  maTvSilentText(),
  null,
  icon: Icons.tv_off_rounded,
);

bool _opening = false;

/// Ouvre la chaîne [index] de [ids] dans le lecteur, les autres pour zapper.
/// [anyOf] : elles montrent toutes la même chose (un match), la première encore
/// dans Ma TV convient.
/// Tant que Ma TV n'a pas répondu, un nouvel appui ne compte pas : chacun
/// ouvrirait son propre lecteur par-dessus le précédent.
Future<void> openMaTvChannels(
  BuildContext context,
  List<String> ids, {
  int index = 0,
  bool anyOf = false,
  MaTvClient? client,
}) async {
  if (ids.isEmpty || _opening) return;
  _opening = true;
  final chans = await (client ?? MaTvClient())
      .channelsByIds(ids)
      .timeout(const Duration(seconds: 8), onTimeout: () => null)
      .whenComplete(() => _opening = false);
  if (!context.mounted) return;
  if (chans == null) {
    sayMaTvSilent(context);
    return;
  }
  final wanted = ids[index.clamp(0, ids.length - 1)];
  var at = chans.indexWhere((c) => c.id == wanted);
  if (at < 0 && anyOf && chans.isNotEmpty) at = 0;
  if (at < 0) {
    // Masquée ou retirée depuis : surtout pas une autre à sa place.
    FloatingNotification.show(
      context,
      'Ma TV',
      'Cette chaîne n’est plus dans Ma TV.',
      null,
      icon: Icons.tv_off_rounded,
    );
    return;
  }
  await Navigator.of(context, rootNavigator: true).push(
    maTvRoute<void>(
      (_) => MaTvPlayerScreen(
        channels: chans,
        startIndex: at,
        categoryId: 'all',
        categoryLabel: '',
      ),
    ),
  );
}
