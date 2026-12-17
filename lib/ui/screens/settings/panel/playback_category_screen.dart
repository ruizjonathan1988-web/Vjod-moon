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
                    // VJOD 5.50 : un seul écran « Jeux » (émulateurs, place sur
                    // l'appareil, dossier des jeux, moteurs intégrés).
                    if (usesNativeGameBackend)
                      _TvSettingsListTile(
                        leading: const Icon(Icons.videogame_asset),
                        title: const Text('Jeux'),
                        subtitle: const Text(
                          'Émulateurs, place sur l\'appareil, dossier de tes jeux',
                        ),
                        onTap: () => context.pushSettingsScreen(
                          const EmulatorCoresScreen(),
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
    // VJOD 5.55 : trois choix comme YouTube ; un appui passe au suivant.
    final mode = VjodBackgroundPlayback.mode;
    Future<void> next() async {
      await VjodBackgroundPlayback.setMode(nextBackgroundMode(mode));
      if (mounted) setState(() {});
    }

    final choice = switch (mode) {
      VjodBackgroundMode.always => vjodText(context, fr: 'Toujours', en: 'Always', ru: 'Всегда', zh: '始终'),
      VjodBackgroundMode.headphones => vjodText(context, fr: 'Avec écouteurs', en: 'With headphones', ru: 'С наушниками', zh: '戴耳机时'),
      VjodBackgroundMode.off => vjodText(context, fr: 'Jamais', en: 'Never', ru: 'Никогда', zh: '从不'),
    };
    return adaptiveListSection(
      children: [
        _TvSettingsListTile(
          leading: const Icon(Icons.headphones_rounded),
          title: Text(vjodText(
            context,
            fr: 'Lecture en arrière-plan',
            en: 'Background playback',
            ru: 'Фоновое воспроизведение',
            zh: '后台播放',
          )),
          subtitle: Text(vjodText(
            context,
            fr: 'Appli réduite ou écran éteint, le son continue (films, séries, direct). Avec écouteurs : seulement quand des écouteurs ou une enceinte sont branchés, et pause si on les débranche.',
            en: 'App in the background or screen off, the sound goes on (films, series, live). With headphones: only when headphones or a speaker are connected, paused when unplugged.',
            ru: 'В фоне или с выключенным экраном звук продолжается. С наушниками: только когда они подключены.',
            zh: '后台或熄屏时继续播放声音。戴耳机时：仅在连接耳机或音箱时。',
          )),
          trailing: Text(choice, style: const TextStyle(fontWeight: FontWeight.w700)),
          onTap: () => unawaited(next()),
        ),
      ],
    );
  }
}
