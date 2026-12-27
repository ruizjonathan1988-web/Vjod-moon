import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/offline/offline_errors.dart';
import '../../../data/services/connectivity_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/adaptive/sf_symbol.dart';

/// Pourquoi la fiche ne s'ouvre pas, en mots simples. Le texte renvoyé par le
/// serveur n'est pas montré : il est technique, et il va dans le journal.
///
/// [online] : l'appareil a du réseau ; [reachable] : le serveur répond.
String detailErrorText(
  Object? error,
  AppLocalizations l10n, {
  bool online = true,
  bool reachable = true,
}) {
  if (!online) {
    return 'Pas de réseau. La fiche s’ouvrira toute seule à son retour.';
  }
  if (!reachable) {
    return 'Le serveur ne répond pas. La fiche s’ouvrira toute seule dès qu’il revient.';
  }
  if (error is TimeoutException) return l10n.unableToConnectToServer;
  if (error is DioException) {
    // Avant le 404 : hors ligne, un titre absent des téléchargements répond
    // aussi « 404 », alors qu'il est peut-être bien sur le serveur.
    if (isOfflineError(error)) return l10n.unableToConnectToServer;
    if (error.response?.statusCode == 404) {
      return 'Ce titre n’est plus sur le serveur.';
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return l10n.unableToConnectToServer;
      default:
        break;
    }
  }
  return 'Cette fiche n’a pas pu s’ouvrir. Réessaie dans un instant.';
}

/// La fiche qui n'a pas pu s'ouvrir, avec « Réessayer » déjà choisi à la
/// télécommande. Elle se recharge seule quand le serveur redevient joignable.
class DetailErrorView extends StatefulWidget {
  final Object? error;
  final VoidCallback onRetry;

  const DetailErrorView({super.key, required this.error, required this.onRetry});

  @override
  State<DetailErrorView> createState() => _DetailErrorViewState();
}

class _DetailErrorViewState extends State<DetailErrorView> {
  ConnectivityService? _connectivity;
  bool _online = true;
  bool _reachable = true;

  @override
  void initState() {
    super.initState();
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<ConnectivityService>()) return;
    final connectivity = getIt<ConnectivityService>();
    _connectivity = connectivity;
    _online = connectivity.isOnline;
    _reachable = connectivity.canReachServer;
    connectivity.addListener(_onConnectivity);
  }

  @override
  void dispose() {
    _connectivity?.removeListener(_onConnectivity);
    super.dispose();
  }

  void _onConnectivity() {
    if (!mounted) return;
    final connectivity = _connectivity!;
    final back = !_reachable && connectivity.canReachServer;
    setState(() {
      _online = connectivity.isOnline;
      _reachable = connectivity.canReachServer;
    });
    if (back) widget.onRetry();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AdaptiveIcon(
              Icons.error_outline,
              color: Colors.white54,
              size: 48,
            ),
            const SizedBox(height: 16),
            Text(
              detailErrorText(
                widget.error,
                l10n,
                online: _online,
                reachable: _reachable,
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            FilledButton(
              autofocus: true,
              onPressed: widget.onRetry,
              child: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
  }
}
