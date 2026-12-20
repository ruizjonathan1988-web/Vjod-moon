import 'web_playback_capabilities_impl_stub.dart'
    if (dart.library.js_interop) 'web_playback_capabilities_impl_web.dart'
    as impl;
import 'web_playback_capabilities_model.dart';

export 'web_playback_capabilities_model.dart';

WebPlaybackCapabilities detectWebPlaybackCapabilities() {
  return impl.detectWebPlaybackCapabilities();
}

/// Version web : demande au navigateur ce qu'il décode sans peiner, pour ne
/// plus envoyer un film 4K ou 10 bits à un ordinateur qui le décoderait au
/// processeur. Ne fait rien hors du web.
Future<void> warmWebDecodeVerdicts() {
  return impl.warmWebDecodeVerdicts();
}
