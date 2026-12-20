import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

/// La couleur de ce qui se lit par l'IPTV (Ma TV), partout dans VJOD : badge
/// des affiches, pastille de la fiche. Le vert reste au serveur, le rouge à
/// « À demander ».
const Color vjodIptvColor = Color(0xFFB48CFF);

/// D'où vient un film ou une série, dit au-dessus de son titre sur la fiche.
enum VjodHeroSource {
  server('Sur le serveur'),
  iptv('Merci l\'IPTV'),
  toRequest('À demander');

  const VjodHeroSource(this.label);
  final String label;

  Color get color => switch (this) {
    VjodHeroSource.server => AppColorScheme.statusAvailable,
    VjodHeroSource.iptv => vjodIptvColor,
    VjodHeroSource.toRequest => AppColorScheme.accent,
  };
}

/// Le serveur d'abord ; sinon l'IPTV ; sinon à demander.
VjodHeroSource vjodHeroSourceOf({required bool onServer, required bool onIptv}) => onServer
    ? VjodHeroSource.server
    : onIptv
    ? VjodHeroSource.iptv
    : VjodHeroSource.toRequest;
