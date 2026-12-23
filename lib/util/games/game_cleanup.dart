// VJOD : un jeu du serveur se joue « comme un film ». Son fichier est
// chargé dans le cache pour la partie, puis effacé quand on quitte, une fois
// la partie envoyée au serveur. Les sauvegardes du jeu (.srm) sont rangées
// ailleurs et ne sont jamais touchées.

import 'romm_service.dart';

/// Whether the cached file of the game just left can go.
///
/// Only a server game ([isLocalGame] false: a game of the device stays where
/// it is), and only once [progressOnServer] says the save state reached the
/// server. If that upload failed, the file stays, so nothing is lost and the
/// next start needs no download. Same when RomM could not take the save: the
/// game could not be fetched from it again either.
bool shouldForgetServerGameFile({
  required bool isLocalGame,
  required bool progressOnServer,
}) =>
    !isLocalGame && progressOnServer && !RommGamesApi.lastSaveKeptHere;
