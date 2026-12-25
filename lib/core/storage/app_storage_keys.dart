/// Stable storage keys shared by the compatibility JSON store and SQLite.
///
/// Keep these values unchanged. They identify the legacy JSON and
/// SharedPreferences data that is imported into the SQLite database once.
const String appLocalPlaylistsStorageKey = 'local_playlists_v1';
const String appPlaybackHistoryStorageKey = 'playback_history_v1';
const String appDownloadHistoryStorageKey = 'download_history_v1';
const String appBatchDownloadStorageKey = 'batch_download_tasks_v1';

const List<String> appStorageKeys = <String>[
  appLocalPlaylistsStorageKey,
  appPlaybackHistoryStorageKey,
  appDownloadHistoryStorageKey,
  appBatchDownloadStorageKey,
];

const String playlistsCollection = 'playlists';
const String playbackHistoryCollection = 'playback_history';
const String downloadHistoryCollection = 'download_history';
const String batchDownloadsCollection = 'batch_downloads';

const Map<String, String> appStorageCollections = <String, String>{
  appLocalPlaylistsStorageKey: playlistsCollection,
  appPlaybackHistoryStorageKey: playbackHistoryCollection,
  appDownloadHistoryStorageKey: downloadHistoryCollection,
  appBatchDownloadStorageKey: batchDownloadsCollection,
};
