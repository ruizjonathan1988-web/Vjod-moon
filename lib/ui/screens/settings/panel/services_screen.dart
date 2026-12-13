part of '../settings_side_panel.dart';

class _ServicesScreen extends StatefulWidget {
  const _ServicesScreen();

  @override
  State<_ServicesScreen> createState() => _ServicesScreenState();
}

class _ServicesScreenState extends State<_ServicesScreen> {
  final _servicesScope = FocusScopeNode(
    debugLabel: 'ServicesSettingsScope',
    traversalEdgeBehavior: TraversalEdgeBehavior.stop,
  );

  @override
  void initState() {
    super.initState();
    // A session switch clears the flag before it knows whether it will get far
    // enough to probe again, so ask here rather than trust what login left.
    final achievements = GetIt.instance<AchievementsService>();
    if (!achievements.available &&
        GetIt.instance.isRegistered<MediaServerClient>()) {
      unawaited(
        achievements.refreshAvailability(GetIt.instance<MediaServerClient>()),
      );
    }
  }

  @override
  void dispose() {
    _servicesScope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final achievementsService = GetIt.instance<AchievementsService>();
    return withCleanSettingsTypography(
      context,
      Scaffold(
        appBar: buildSettingsAppBar(context, Text(l10n.integrations)),
        body: FocusScope(
          node: _servicesScope,
          autofocus: true,
          // The plugin probe lands after sign in, so the list waits on it
          // rather than reading the flag once and never hearing the answer.
          child: ListenableBuilder(
            listenable: achievementsService,
            builder: (context, _) => _buildList(l10n, achievementsService),
          ),
        ),
      ),
    );
  }

  Widget _buildList(AppLocalizations l10n, AchievementsService achievements) {
    final seerrLabel = GetIt.instance<SeerrPreferences>().labelOrDefault(
      l10n.seerr,
    );
    return ListView(
      children: [
        adaptiveListSection(
          children: [
            _TvSettingsListTile(
              autofocus: true,
              leading: Image.asset(
                'assets/icons/seerr.png',
                width: 24,
                height: 24,
              ),
              title: Text(seerrLabel),
              subtitle: Text(l10n.mediaRequestIntegration),
              onTap: () =>
                  context.pushSettingsScreen(const SeerrConfigScreen()),
            ),
            // VJOD : demandes de jeux, l'équivalent de Seerr pour les jeux.
            _TvSettingsListTile(
              leading: const Icon(Icons.sports_esports_outlined),
              title: const Text('Demandes de jeux'),
              subtitle: const Text('SeerrNG'),
              onTap: () =>
                  context.pushSettingsScreen(const GameRequestsConfigScreen()),
            ),
            // VJOD 5.32 : demandes de sport (Sportarr).
            _TvSettingsListTile(
              leading: const Icon(Icons.sports_soccer_outlined),
              title: const Text('Sport'),
              subtitle: const Text('Sportarr'),
              onTap: () =>
                  context.pushSettingsScreen(const SportConfigScreen()),
            ),
            // VJOD : RomM aussi ici, car la bibliothèque Jeux (où est son
            // bouton) n'apparaît qu'une fois des jeux connus.
            _TvSettingsListTile(
              leading: const Icon(Icons.videogame_asset_outlined),
              title: const Text('Bibliothèque de jeux'),
              subtitle: const Text('RomM'),
              onTap: () =>
                  context.pushSettingsScreen(const RommSettingsScreen()),
            ),
            if (achievements.available)
              _TvSettingsListTile(
                leading: const Icon(
                  Icons.military_tech,
                  color: Color(0xFFFFC107),
                ),
                title: Text(l10n.achievementBadges),
                subtitle: Text(l10n.achievementBadgesSubtitle),
                onTap: () => context.pushSettingsScreen(
                  const AchievementsScreen(),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
