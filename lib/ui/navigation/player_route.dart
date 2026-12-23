import 'dart:async';

import 'package:go_router/go_router.dart';

import '../../data/models/aggregated_item.dart';
import 'destinations.dart';

/// Whether [item] plays on the music screen rather than the video one.
bool playsOnAudioScreen(AggregatedItem item) =>
    item.type == 'Audio' ||
    item.type == 'MusicAlbum' ||
    item.type == 'AudioBook' ||
    item.rawData['MediaType'] == 'Audio';

/// Puts the player [item] needs on screen, for playback started from
/// elsewhere: a title sent from a phone, or a group's queue.
///
/// Players are pushed over whichever tab is open, so the router's uri stays on
/// that tab and only the match list names what is showing. Reading the uri
/// stacked a second player on the first at every title sent.
void showPlayerFor(GoRouter router, AggregatedItem item) {
  final matches = router.routerDelegate.currentConfiguration.matches;
  final current = matches.isEmpty ? '' : matches.last.matchedLocation;
  final wanted = playsOnAudioScreen(item)
      ? Destinations.audioPlayer
      : Destinations.videoPlayer;
  if (current == wanted) return;
  if (current == Destinations.audioPlayer) {
    // Music opened over a film: that film's screen is still there, and takes
    // the new title.
    if (matches.length > 1 &&
        matches[matches.length - 2].matchedLocation == wanted) {
      router.pop();
      return;
    }
    // The music screen has no picture. Closing it doesn't stop playback, so it
    // can go. The video screen does stop it on its way out, which is why music
    // still opens over it rather than instead of it.
    unawaited(router.pushReplacement(wanted));
    return;
  }
  unawaited(router.push(wanted));
}
