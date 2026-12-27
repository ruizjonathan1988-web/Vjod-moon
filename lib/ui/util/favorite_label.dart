import '../../l10n/app_localizations.dart';
import '../../preference/preference_constants.dart';

/// The kinds of favorites, in the language of the app.
String favoriteTypeLabel(FavoriteTypeFilter type, AppLocalizations l10n) =>
    switch (type) {
      FavoriteTypeFilter.all => l10n.all,
      FavoriteTypeFilter.movie => l10n.movies,
      FavoriteTypeFilter.series => l10n.series,
      FavoriteTypeFilter.episode => l10n.episodes,
      FavoriteTypeFilter.person => l10n.people,
      FavoriteTypeFilter.musicVideo => l10n.musicVideos,
      FavoriteTypeFilter.musicAlbum => l10n.albums,
      FavoriteTypeFilter.musicArtist => l10n.artists,
      FavoriteTypeFilter.audio => l10n.songs,
      FavoriteTypeFilter.collection => l10n.collections,
    };

/// The name of a home row of favorites, « Favoris · Films ».
String favoriteRowLabel(FavoriteTypeFilter type, AppLocalizations l10n) =>
    '${l10n.favorites} · ${favoriteTypeLabel(type, l10n)}';
