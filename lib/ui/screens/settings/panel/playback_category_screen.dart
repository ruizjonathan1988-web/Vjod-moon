part of '../settings_side_panel.dart';

class _PlaybackCategoryScreen extends StatelessWidget {
  const _PlaybackCategoryScreen();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return withCleanSettingsTypography(
      context,
      Scaffold(
        appBar: buildSettingsAppBar(context, Text(l10n.playback)),
        // Rebuild on preference changes so the Emulator Cores tile appears or
        // disappears the moment the emulator backend toggle flips.
        body: ListenableBuilder(
          listenable: GetIt.instance<UserPreferences>(),
          builder: (context, _) => ListView(
            children: [
              _SectionHeader(l10n.video),
              adaptiveListSection(
                children: [
                  _TvSettingsListTile(
                    autofocus: true,
                    leading: const Icon(Icons.play_circle),
                    title: Text(l10n.player),
                    subtitle: Text(l10n.playerSettingsSubtitle),
                    onTap: () =>
                        context.pushSettingsScreen(const _VideoPlaybackScreen()),
                  ),
                  _TvSettingsListTile(
                    leading: const Icon(Icons.high_quality_outlined),
                    title: Text(l10n.qualityAndDecoding),
                    subtitle: Text(l10n.qualityAndDecodingSubtitle),
                    onTap: () => context.pushSettingsScreen(
                      const _QualityDecodingScreen(),
                    ),
                  ),
                ],
              ),
              if (VjodBackgroundPlayback.supported) const _VjodBackgroundTile(),
              _SectionHeader(l10n.settingsAudioAndSubtitlesSection),
              adaptiveListSection(
                children: [
                  _TvSettingsListTile(
                    leading: const Icon(Icons.volume_up),
                    title: Text(l10n.audio),
                    subtitle: Text(l10n.settingsAudioPreferencesSubtitle),
                    onTap: () => context.pushSettingsScreen(
                      const _AudioPreferencesScreen(),
                    ),
                  ),
                  _TvSettingsListTile(
                    leading: const Icon(Icons.subtitles),
                    title: Text(l10n.subtitles),
                    subtitle: Text(l10n.subtitlePreferencesDescription),
                    onTap: () => context.pushSettingsScreen(
                      const SubtitleSettingsScreen(),
                    ),
                  ),
                ],
              ),
              _SectionHeader(l10n.settingsSkippingAndQueueSection),
              adaptiveListSection(
                children: [
                  _TvSettingsListTile(
                    leading: const Icon(Icons.queue_play_next),
                    title: Text(l10n.skippingAndAutoplay),
                    subtitle: Text(l10n.settingsAutomationAndQueueSubtitle),
                    onTap: () => context.pushSettingsScreen(
                      const _AutomationQueueScreen(),
                    ),
                  ),
                ],
              ),
              _SectionHeader(l10n.settingsWatchTogetherSection),
              adaptiveListSection(
                children: [
                  _TvSettingsListTile(
                    leading: const Icon(Icons.groups),
                    title: Text(l10n.syncPlay),
                    subtitle: Text(l10n.settingsSyncplaySubtitle),
                    onTap: () => context.pushSettingsScreen(
                      const _SyncPlaySettingsScreen(),
                    ),
                  ),
                ],
              ),
              if (canToggleGameBackend || usesNativeGameBackend) ...[
                _SectionHeader(l10n.games),
                adaptiveListSection(
                  children: [
                    if (canToggleGameBackend)
                      SwitchPreferenceTile(
                        preference: UserPreferences.useNativeEmulator,
                        title: l10n.useNativeEmulator,
                        subtitle: l10n.useNativeEmulatorSubtitle,
                        icon: Icons.sports_esports,
                      ),
                    if (usesOnScreenControls)
                      EnumPreferenceTile<GamePlaybackOrientation>(
                        preference: UserPreferences.gamePlaybackOrientation,
                        title: l10n.gameOrientation,
                        description: l10n.gameOrientationSubtitle,
                        icon: Icons.screen_rotation_outlined,
                        labelOf: (v) => switch (v) {
                          GamePlaybackOrientation.landscape => l10n.landscape,
                          GamePlaybackOrientation.portrait => l10n.portrait,
                          GamePlaybackOrientation.auto => l10n.auto,
                        },
                      ),
                    if (supportsCoreDownloads && usesNativeGameBackend)
                      _TvSettingsListTile(
                        leading: const Icon(Icons.videogame_asset),
                        title: Text(l10n.emulatorCores),
                        subtitle: Text(l10n.emulatorCoresSubtitle),
                        onTap: () => context.pushSettingsScreen(
                          const EmulatorCoresScreen(),
                        ),
                      ),
                    if (usesNativeGameBackend)
                      _TvSettingsListTile(
                        leading: const Icon(Icons.sd_storage),
                        title: Text(l10n.downloadedGames),
                        subtitle: Text(l10n.downloadedGamesSubtitle),
                        onTap: () => context.pushSettingsScreen(
                          const DownloadedGamesScreen(),
                        ),
                      ),
                    if (usesNativeGameBackend && deviceGamesSettingsAvailable)
                      _TvSettingsListTile(
                        leading: const Icon(Icons.folder_special),
                        title: const Text('Jeux sur l\'appareil'),
                        subtitle: const Text(
                          'Dossier de tes jeux, recherche de nouveaux jeux',
                        ),
                        onTap: () => context.pushSettingsScreen(
                          const DeviceGamesSettingsScreen(),
                        ),
                      ),
                  ],
                ),
              ],
              // Everything left on Advanced Playback is either Android player
              // routing or mpv, so other platforms would open an empty screen.
              if (PlatformDetection.isAndroid ||
                  (!PlatformDetection.isTV &&
                      !PlatformDetection.isIOS &&
                      !PlatformDetection.isWeb)) ...[
                _SectionHeader(l10n.settingsAdvancedSection),
                adaptiveListSection(
                  children: [
                    _TvSettingsListTile(
                      leading: const Icon(Icons.settings),
                      title: Text(l10n.advancedPlayback),
                      subtitle: Text(l10n.advancedPlaybackSubtitle),
                      onTap: () => context.pushSettingsScreen(
                        const _AdvancedOptionsScreen(),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}


/// « Écran éteint ou appli réduite » (VJOD 4.17): Ma TV channels and IPTV
/// films play on, with a notification to pause or stop.
class _VjodBackgroundTile extends StatefulWidget {
  const _VjodBackgroundTile();

  @override
  State<_VjodBackgroundTile> createState() => _VjodBackgroundTileState();
}

class _VjodBackgroundTileState extends State<_VjodBackgroundTile> {
  @override
  Widget build(BuildContext context) {
    final on = VjodBackgroundPlayback.enabled;
    Future<void> set(bool v) async {
      await VjodBackgroundPlayback.setEnabled(v);
      if (mounted) setState(() {});
    }

    return adaptiveListSection(
      children: [
        _TvSettingsListTile(
          leading: const Icon(Icons.headphones_rounded),
          title: Text(vjodText(
            context,
            fr: 'Continuer écran éteint ou appli réduite',
            en: 'Keep playing with the screen off or the app in the background',
            ru: 'Играть с выключенным экраном или в фоне',
            zh: '熄屏或后台时继续播放',
          )),
          subtitle: Text(vjodText(
            context,
            fr: 'Chaînes de Ma TV et films IPTV : le son continue, une notification permet de mettre en pause ou d\'arrêter',
            en: 'Ma TV channels and IPTV films: the sound goes on, a notification pauses or stops it',
            ru: 'Каналы Ma TV и IPTV-фильмы: звук продолжается, уведомление ставит на паузу',
            zh: 'Ma TV 频道和 IPTV 影片：声音继续，可在通知中暂停或停止',
          )),
          trailing: Switch(value: on, onChanged: (v) => unawaited(set(v))),
          onTap: () => unawaited(set(!on)),
        ),
      ],
    );
  }
}
