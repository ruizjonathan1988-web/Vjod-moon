import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/services/media_server_client_factory.dart';
import '../../../util/episode_playability.dart';
import '../../../util/vjod_log.dart';
import '../../navigation/destinations.dart';
import '../../navigation/playback_launcher.dart';
import 'item_detail_screen.dart' show shouldForceTranscodeForDolbyVisionQueue;

/// Lance [episode] d'un seul appui, là où il s'était arrêté, puis la suite de
/// [shown] (les épisodes affichés). Mêmes précautions que « Regarder » sur la
/// fiche de l'épisode : les épisodes pas encore là sont sautés, un ancien
/// choix de débit est oublié, et une télé sans Dolby Vision reçoit une image
/// convertie.
Future<bool> playEpisodeThenNext(
  BuildContext context,
  AggregatedItem episode,
  List<AggregatedItem> shown,
) {
  final manager = GetIt.instance<PlaybackManager>();
  final at = shown.indexWhere((e) => e.id == episode.id);
  final next = at < 0
      ? const <AggregatedItem>[]
      : shown.sublist(at + 1).where(isEligibleNextEpisodeCandidate);
  final started =
      !episode.isPlayed &&
      ((episode.playbackPosition?.inMilliseconds ?? 0) > 0 ||
          (episode.playedPercentage ?? 0) > 0);
  return launchPlayerWhilePreparing(
    context,
    manager: manager,
    destination: Destinations.videoPlayer,
    startPlayback: (session) async {
      // « Lecture avancée » peut avoir laissé un débit réduit.
      manager.setBitrateOverride(null);
      // Les épisodes affichés n'ont pas le détail de leur image.
      final target = await _withMediaSources(episode);
      ensureLaunchStillWanted(session);
      final transcode =
          context.mounted &&
          await shouldForceTranscodeForDolbyVisionQueue(context, [target]);
      await runPlaybackStart(
        session,
        () => manager.playItems(
          [target, ...next],
          startPosition: started
              ? (episode.playbackPosition ?? Duration.zero)
              : Duration.zero,
          enableDirectPlay: !transcode,
          enableDirectStream: !transcode,
        ),
      );
      return true;
    },
  );
}

Future<AggregatedItem> _withMediaSources(AggregatedItem episode) async {
  if (episode.mediaSources.isNotEmpty) return episode;
  try {
    final getIt = GetIt.instance;
    final client =
        getIt<MediaServerClientFactory>().getClientIfExists(episode.serverId) ??
        getIt<MediaServerClient>();
    final full = await client.itemsApi.getItem(episode.id);
    return AggregatedItem(
      id: episode.id,
      serverId: episode.serverId,
      rawData: Map<String, dynamic>.from(full),
    );
  } catch (e) {
    // Le lecteur demande lui-même ce qui manque.
    vjodLogError('Fiche : détail de l’épisode', e);
    return episode;
  }
}
