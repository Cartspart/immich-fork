import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/album_sorter/data/album_sorter_sql.dart';
import 'package:immich_mobile/fork/album_sorter/data/album_sorter_store.dart';
import 'package:immich_mobile/fork/album_sorter/logic/sorter_session.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/utils/option.dart';

/// One photo, loaded by id (for the carousel and the grid pictures).
final sorterAssetProvider = FutureProvider.autoDispose.family<RemoteAsset?, String>(
  (ref, id) => ref.watch(driftProvider).remoteAssetRepository.get(id),
);

/// [AlbumSorterOps] on top of the app's own services, so album changes, the local database and the album list all stay
/// in step with the rest of the app.
class AppAlbumSorterOps implements AlbumSorterOps {
  final WidgetRef _ref;

  const AppAlbumSorterOps(this._ref);

  Drift get _db => _ref.read(driftProvider);

  String get _userId {
    final user = _ref.read(currentUserProvider);
    if (user == null) {
      throw Exception('User not logged in');
    }
    return user.id;
  }

  /// The user's own albums as sorter tiles, most recently updated first (the first-use order).
  List<SorterAlbum> ownAlbums() {
    final userId = _userId;
    final albums = _ref.read(remoteAlbumProvider).albums.where((a) => a.ownerId == userId).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [for (final a in albums) SorterAlbum(id: a.id, name: a.name, coverAssetId: a.thumbnailAssetId)];
  }

  Future<void> refreshAlbums() => _ref.read(remoteAlbumProvider.notifier).refresh();

  @override
  Future<List<String>> orderedAssetIds(AlbumSorterConfig config) async {
    final statement = AlbumSorterSql.orderedIds(
      userIds: [_userId],
      field: config.field,
      ascending: config.ascending,
      albumId: config.albumId,
      onlyUnsorted: config.onlyUnsorted,
    );
    final rows = await _db.customSelect(statement.sql, variables: statement.variables).get();
    return [for (final row in rows) row.read<String>('id')];
  }

  /// The id of the first photo after [afterMs] (in the config's order and scope), or null if nothing is left.
  Future<String?> firstIdAfter(AlbumSorterConfig config, int afterMs) async {
    final statement = AlbumSorterSql.orderedIds(
      userIds: [_userId],
      field: config.field,
      ascending: config.ascending,
      albumId: config.albumId,
      onlyUnsorted: config.onlyUnsorted,
      afterMs: afterMs,
      limit: 1,
    );
    final rows = await _db.customSelect(statement.sql, variables: statement.variables).get();
    return rows.isEmpty ? null : rows.first.read<String>('id');
  }

  /// The photo's timestamp for [field], in ms since the epoch.
  Future<int?> timeOf(String assetId, SorterOrderField field) async {
    final statement = AlbumSorterSql.timeOf(assetId, field);
    final rows = await _db.customSelect(statement.sql, variables: statement.variables).get();
    return rows.isEmpty ? null : rows.first.read<int?>('t');
  }

  /// Remembers [ms] as where to continue for [albumId] (null: all photos) in [field] order, if it is further along than what was saved.
  Future<void> saveResume(String? albumId, SorterOrderField field, bool ascending, int ms) async {
    final store = AlbumSorterStore(_db);
    final prefs = await store.load();
    final old = prefs.resumeFor(albumId, field);
    if (old != null && (ascending ? ms <= old : ms >= old)) {
      return;
    }
    await store.save(prefs.copyWith(resume: {...prefs.resume, AlbumSorterPrefs.resumeKey(albumId, field): ms}));
  }

  @override
  Future<void> setFavorite(String assetId, bool favorite) =>
      _ref.read(assetServiceProvider).update([assetId], isFavorite: Option.some(favorite));

  @override
  Future<Map<String, Set<String>>> loadMembership(List<String> assetIds) async {
    if (assetIds.isEmpty) {
      return const {};
    }
    final statement = AlbumSorterSql.membership(assetIds);
    final rows = await _db.customSelect(statement.sql, variables: statement.variables).get();
    final result = <String, Set<String>>{};
    for (final row in rows) {
      result.putIfAbsent(row.read<String>('asset_id'), () => <String>{}).add(row.read<String>('album_id'));
    }
    return result;
  }

  @override
  Future<void> addToAlbum(String albumId, String assetId) async {
    final result = await _ref.read(remoteAlbumProvider.notifier).addAssets(albumId, [assetId]);
    if (result.added == 0 && result.failed > 0) {
      throw Exception('The server did not add the photo');
    }
  }

  @override
  Future<void> removeFromAlbum(String albumId, String assetId) async {
    await _ref.read(remoteAlbumServiceProvider).removeAssets(albumId: albumId, assetIds: [assetId]);
  }

  @override
  Future<SorterAlbum> createAlbum(String name, String assetId) async {
    final album = await _ref.read(remoteAlbumProvider.notifier).createAlbum(title: name, assetIds: [assetId]);
    if (album == null) {
      throw Exception('The album was not created');
    }
    return SorterAlbum(id: album.id, name: album.name, coverAssetId: album.thumbnailAssetId ?? assetId);
  }

  @override
  Future<void> trash(String assetId) => _ref.read(assetServiceProvider).trash([assetId]);

  @override
  Future<void> restore(String assetId) => _ref.read(assetServiceProvider).restoreTrash([assetId]);

  @override
  Future<void> saveAlbumOrder(List<String> albumIds) async {
    final store = AlbumSorterStore(_db);
    await store.save((await store.load()).copyWith(albumOrder: albumIds));
  }
}
