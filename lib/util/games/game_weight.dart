import '../device_performance.dart';

/// The weight rule: a heavy server game on a small device is better copied
/// to the device's « Jeux » folder, since the server copy has to be fully
/// fetched before it starts, and a small box does it slowly and keeps little
/// room for it.

/// From this size a server game counts as heavy (300 Mo): PlayStation, PSP
/// and other disc games, never cartridge games.
const int heavyServerGameBytes = 300 * 1024 * 1024;

/// Label shown on a heavy server game on a small device.
const String betterOnDeviceLabel = 'Mieux sur l\'appareil';

/// Whether this device counts as small for the weight rule: the one VJOD
/// already runs in its light tier (little memory, old Fire TV sticks).
bool isSmallGameDevice(DevicePerformanceTier tier) =>
    tier == DevicePerformanceTier.reduced;

/// Whether a server game of [sizeBytes] shows « Mieux sur l'appareil ».
/// An unknown size (0 or less) never does, and neither does a game that
/// already has a copy on the device.
bool serverGameBetterOnDevice({
  required int sizeBytes,
  required DevicePerformanceTier tier,
  bool hasDeviceCopy = false,
}) =>
    !hasDeviceCopy &&
    sizeBytes >= heavyServerGameBytes &&
    isSmallGameDevice(tier);

/// One French sentence explaining the label, with the game's size.
String betterOnDeviceExplanation(int sizeBytes) {
  final mo = (sizeBytes / (1024 * 1024)).round();
  final size = mo >= 1024
      ? '${(mo / 1024).toStringAsFixed(1).replaceAll('.', ',')} Go'
      : '$mo Mo';
  return 'Ce jeu pèse $size : sur cette box, il démarre bien plus vite une '
      'fois copié dans le dossier Jeux de l\'appareil.';
}

/// Un disque PlayStation est un CD : 700 Mo au plus, moins une fois
/// compressé. Au-delà de 900 Mo, un seul fichier de disque rangé avec la
/// PS1 est presque sûrement un DVD de PS2.
const int ps1DiscMaxBytes = 900 * 1024 * 1024;

const Set<String> _singleDiscExtensions = {'chd', 'iso', 'cso', 'bin', 'img'};

/// Le message à montrer quand un jeu est rangé dans la mauvaise console
/// (« The Legend of Spyro » de PS2 dans le dossier psx), ou null. Un tel jeu
/// ne peut démarrer sur aucun appareil : mieux vaut le dire que laisser
/// croire qu'il est trop lourd. Pur, testé.
String? misfiledGameMessage({
  required String core,
  required String fileName,
  required int sizeBytes,
}) {
  if (core != 'psx' || sizeBytes <= ps1DiscMaxBytes) return null;
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
  if (!_singleDiscExtensions.contains(ext)) return null;
  return 'Ce jeu est trop gros pour un disque PS1 : c\'est sûrement un jeu PS2 '
      'rangé avec la PS1. VJOD ne fait pas tourner la PS2. Range-le dans un '
      'dossier ps2 sur le serveur ; il ne pourra se jouer que depuis le PC.';
}
