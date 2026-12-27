part of '../settings_side_panel.dart';

/// Une des six familles de réglages, et les pages qu'elle réunit.
class _SettingsFamily {
  final String id;
  final IconData icon;
  final String title;
  final List<_PanelEntry> pages;

  const _SettingsFamily({
    required this.id,
    required this.icon,
    required this.title,
    required this.pages,
  });

  String get summary => [for (final p in pages) p.title].join(' · ');
}

/// Tous les réglages, rangés en six familles. Chaque page d'avant y est :
/// une page peut servir deux familles (« Performance » et « Langue et
/// horloge » s'ouvrent sur Général). [openAdmin] null : pas administrateur.
List<_SettingsFamily> _settingsFamilies(
  BuildContext context,
  AppLocalizations l10n, {
  required VoidCallback? openAdmin,
  required VoidCallback closePanel,
}) {
  _PanelEntry page(IconData icon, String title, String subtitle, Widget Function() screen) =>
      _PanelEntry(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: () => context.pushSettingsScreen(screen()),
      );
  String t(String fr, String en, String ru, String zh) =>
      vjodText(context, fr: fr, en: en, ru: ru, zh: zh);

  final general = l10n.settingsGeneralSubtitle;
  return [
    _SettingsFamily(
      id: 'affichage',
      icon: Icons.home_outlined,
      title: t('Affichage', 'Display', 'Экран', '显示'),
      pages: [
        page(Icons.auto_awesome_rounded, l10n.ambianceTitle, l10n.ambianceIntro,
            () => const _AmbianceScreen()),
        page(Icons.home, l10n.homeScreen, l10n.settingsHomeScreenSubtitle,
            () => const _HomeScreenCategoryScreen()),
        page(Icons.navigation, l10n.navigationBar, l10n.navbarStyleToolbarAppearance,
            () => const _NavigationCategoryScreen()),
        page(Icons.palette, l10n.appearance, l10n.settingsAppearanceSubtitle,
            () => const _AppearanceScreen()),
        page(Icons.language, t('Langue et horloge', 'Language and clock', 'Язык и часы', '语言和时钟'),
            general, () => const _GeneralScreen()),
      ],
    ),
    _SettingsFamily(
      id: 'image-son',
      icon: Icons.graphic_eq_rounded,
      title: t('Image et son', 'Picture and sound', 'Изображение и звук', '画面和声音'),
      pages: [
        page(Icons.play_circle, l10n.playback, l10n.settingsPlaybackSubtitle,
            () => const _PlaybackCategoryScreen()),
        page(Icons.high_quality_outlined, l10n.qualityAndDecoding, l10n.qualityAndDecodingSubtitle,
            () => const _QualityDecodingScreen()),
        page(Icons.audiotrack, l10n.audio, l10n.settingsAudioPreferencesSubtitle,
            () => const _AudioPreferencesScreen()),
        page(Icons.closed_caption_outlined, l10n.subtitles, l10n.subtitlePreferencesDescription,
            () => const SubtitleSettingsScreen()),
      ],
    ),
    _SettingsFamily(
      id: 'ma-tv-sport',
      icon: Icons.live_tv_rounded,
      title: t('Ma TV et sport', 'Live TV and sport', 'ТВ и спорт', '电视和体育'),
      pages: [
        page(
          Icons.live_tv_rounded,
          t('Qualité des chaînes', 'Channel quality', 'Качество каналов', '频道画质'),
          l10n.settingsLiveTvDirectSubtitle,
          () => const _QualityDecodingScreen(),
        ),
        if (MaTvClient().isConfigured)
          _PanelEntry(
            icon: Icons.scoreboard_outlined,
            title: t('Mes sports et mes équipes', 'My sports and teams', 'Мой спорт', '我的体育'),
            subtitle: t('Les matchs, les scores et le zéro spoiler', 'Matches, scores, no spoilers',
                'Матчи и счёт', '比赛和比分'),
            onTap: () {
              final root = Navigator.of(context, rootNavigator: true);
              closePanel();
              root.push(maTvRoute((_) => const MaTvSportsScreen()));
            },
          ),
        page(Icons.sports_soccer_outlined,
            t('Demandes de sport', 'Sport requests', 'Запросы спорта', '体育请求'),
            t('Demander un match ou une compétition', 'Request a match or a league', 'Sportarr', 'Sportarr'),
            () => const SportConfigScreen()),
      ],
    ),
    _SettingsFamily(
      id: 'jeux',
      icon: Icons.sports_esports_outlined,
      title: t('Jeux et manettes', 'Games and gamepads', 'Игры', '游戏和手柄'),
      pages: [
        page(Icons.videogame_asset_outlined,
            t('Bibliothèque de jeux', 'Game library', 'Библиотека игр', '游戏库'), 'RomM',
            () => const RommSettingsScreen()),
        page(Icons.add_rounded, t('Demandes de jeux', 'Game requests', 'Запросы игр', '游戏请求'),
            'SeerrNG', () => const GameRequestsConfigScreen()),
        if (usesNativeGameBackend)
          page(
            Icons.videogame_asset,
            t('Jeux sur l\'appareil', 'Games on this device', 'Игры на устройстве', '本机游戏'),
            t('Émulateurs, place prise, dossier de tes jeux', 'Emulators, storage, games folder',
                'Эмуляторы, память', '模拟器和存储'),
            () => const EmulatorCoresScreen(),
          ),
        if (GamepadNavigationScope.isConfigurable)
          page(Icons.gamepad_outlined, l10n.gamepadNavigation, l10n.gamepadNavigationDescription,
              () => const _AppearanceScreen()),
        page(
          Icons.auto_awesome_rounded,
          'Aura, le jeu de cinéma',
          vjodAuraOn() ? 'Bouton Pop · proposer des films à la maison' : 'Coupé',
          () => const AuraSettingsScreen(),
        ),
      ],
    ),
    _SettingsFamily(
      id: 'profils',
      icon: Icons.person_outline_rounded,
      title: t('Profils et enfants', 'Profiles and kids', 'Профили и дети', '用户和儿童'),
      pages: [
        page(Icons.lock, l10n.account, l10n.settingsAccountSubtitle, () => const _AccountScreen()),
        page(Icons.pin, l10n.pinCode, l10n.requirePinToAccess, () => const PinCodeSettingsScreen()),
        page(Icons.child_care, l10n.kidsMode, l10n.kidsModeSubtitle, () => const _AccountScreen()),
        page(Icons.family_restroom, l10n.parentalControls, l10n.contentRatingRestrictions,
            () => const ParentalSettingsScreen()),
      ],
    ),
    _SettingsFamily(
      id: 'aide',
      icon: Icons.info_outline,
      title: t('Aide et entretien', 'Help and upkeep', 'Помощь', '帮助和维护'),
      pages: [
        if (openAdmin != null)
          _PanelEntry(
            icon: Icons.admin_panel_settings,
            title: l10n.administration,
            subtitle: l10n.settingsAdministrationSubtitle,
            onTap: openAdmin,
          ),
        page(Icons.hub, t('Demandes et services', 'Requests and services', 'Запросы и сервисы', '请求和服务'),
            l10n.settingsServicesSubtitle, () => const _ServicesScreen()),
        if (PlatformDetection.isAndroid)
          page(
            Icons.speed_rounded,
            l10n.performanceMode,
            t('Si VJOD rame sur cet appareil', 'If VJOD feels slow on this device',
                'Если VJOD тормозит', '如果 VJOD 运行缓慢'),
            () => const _GeneralScreen(),
          ),
        // The image cache lives here, so the entry stays on every native
        // platform. The download sections inside gate themselves.
        if (!PlatformDetection.isWeb)
          page(Icons.download_for_offline, l10n.storageAndDownloads, l10n.settingsStorageSubtitle,
              () => const DownloadSettingsScreen()),
        page(Icons.info_outline,
            t('À propos et nouveautés', 'About and what\'s new', 'О приложении', '关于和更新'),
            l10n.settingsAboutSubtitle, () => const _AboutCategoryScreen()),
      ],
    ),
  ];
}

/// L'accueil des réglages : « Souvent changés », puis les six familles, sur
/// deux colonnes quand la place le permet.
class _SettingsHome extends StatelessWidget {
  final List<_SettingsFamily> Function(BuildContext) families;
  final FocusNode? firstFocus;

  const _SettingsHome({required this.families, this.firstFocus});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final list = families(context);
    final often = <(String, Widget Function())>[
      (l10n.subtitleSize, () => const SubtitleCustomizationScreen()),
      (l10n.defaultAudioLanguage, () => const _AudioPreferencesScreen()),
      (l10n.nightMode, () => const _AudioPreferencesScreen()),
      (l10n.clock, () => const _GeneralScreen()),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 620 ? 2 : 1;
        const gap = 12.0, side = 16.0;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(side, 8, side, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _title(vjodText(context,
                  fr: 'Souvent changés', en: 'Often changed', ru: 'Часто меняют', zh: '常用')),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final (i, (label, screen)) in often.indexed)
                    VjodFocusable(
                      focusNode: i == 0 ? firstFocus : null,
                      onTap: () => context.pushSettingsScreen(screen()),
                      builder: (context, focused) => VjodButton(
                        label: label,
                        compact: true,
                        ringed: focused,
                        onTap: () => context.pushSettingsScreen(screen()),
                      ),
                    ),
                ],
              ),
              _title(vjodText(context,
                  fr: 'Tout régler', en: 'All settings', ru: 'Все настройки', zh: '全部设置')),
              // Deux tuiles côte à côte ont la même hauteur.
              for (var i = 0; i < list.length; i += columns)
                Padding(
                  padding: const EdgeInsets.only(bottom: gap),
                  child: IntrinsicHeight(
                    child: Row(
                      spacing: gap,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final f in list.skip(i).take(columns))
                          Expanded(child: _FamilyTile(family: f, families: families)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Text(
      text,
      style: TextStyle(color: vjodInk, fontSize: 20, fontWeight: FontWeight.w700),
    ),
  );
}

class _FamilyTile extends StatelessWidget {
  final _SettingsFamily family;
  final List<_SettingsFamily> Function(BuildContext) families;
  const _FamilyTile({required this.family, required this.families});

  @override
  Widget build(BuildContext context) {
    void open() => context.pushSettingsScreen(_FamilyScreen(id: family.id, families: families));
    return VjodFocusable(
      key: ValueKey('famille-${family.id}'),
      onTap: open,
      onFocusChange: (focused) {
        if (focused) _ensureSettingsTileVisible(context, alignment: 0.5);
      },
      builder: (context, focused) => Container(
        constraints: const BoxConstraints(minHeight: 76),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppColorScheme.surfaceVariant,
          borderRadius: BorderRadius.circular(14),
          boxShadow: vjodFocusRing(0.7, on: focused),
        ),
        child: Row(
          children: [
            Icon(family.icon, size: 26, color: vjodInk),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    family.title,
                    style: TextStyle(color: vjodInk, fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    family.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 14),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: vjodInk.withValues(alpha: 0.6)),
          ],
        ),
      ),
    );
  }
}

/// Les pages d'une famille, relues à chaque réglage changé : la langue, ou
/// un sous-titre qui dit l'état, suivent au retour.
class _FamilyScreen extends StatelessWidget {
  final String id;
  final List<_SettingsFamily> Function(BuildContext) families;
  const _FamilyScreen({required this.id, required this.families});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: GetIt.instance<UserPreferences>(),
    builder: (context, _) {
      final family = families(context).firstWhere((f) => f.id == id);
      return Scaffold(
        appBar: buildSettingsAppBar(context, Text(family.title)),
        body: ListView(
          children: [
            adaptiveListSection(
              children: [for (final p in family.pages) _PanelEntryTile(entry: p)],
            ),
          ],
        ),
      );
    },
  );
}
