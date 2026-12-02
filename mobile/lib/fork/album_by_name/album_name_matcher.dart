import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/device_albums/logic/device_album_organizer.dart';
import 'package:logging/logging.dart';

/// Names of the device albums a photo is in. Injected so the matcher can be tested without a database.
typedef LocalAlbumNames = Future<List<String>> Function(String localAssetId);

/// Id of the user's own server album with exactly this name, or null if there is none.
typedef FindOwnAlbumByName = Future<String?> Function(String name);

/// Adds the uploaded photo to the server album. Returns how many assets were actually added (0 if it was already there).
typedef LinkToAlbum = Future<int> Function(String albumId, String remoteAssetId, LocalAsset source);

/// After a photo is uploaded, adds it to each server album that has the same name as a device album the photo is in.
///
/// * Only albums that already exist on the server (and that you own) are used; nothing is ever created.
/// * Names must match exactly (same spelling and capitals).
/// * A photo in several device albums goes into every matching server album.
/// * The phone's built-in "all photos" album ("Recent") is ignored.
/// * It never throws: a failure is logged and the upload itself is unaffected.
class AlbumNameMatcher {
  static final _log = Logger('AlbumNameMatcher');

  final LocalAlbumNames _localAlbumNames;
  final FindOwnAlbumByName _findOwnAlbumByName;
  final LinkToAlbum _link;

  const AlbumNameMatcher({
    required LocalAlbumNames localAlbumNames,
    required FindOwnAlbumByName findOwnAlbumByName,
    required LinkToAlbum link,
  }) : _localAlbumNames = localAlbumNames,
       _findOwnAlbumByName = findOwnAlbumByName,
       _link = link;

  /// Device album names for a photo, read from the app database (system "all photos" albums excluded).
  static LocalAlbumNames namesFromDatabase(Drift db) => (localAssetId) async {
    final query = db.localAlbumAssetEntity.select().join([
      innerJoin(db.localAlbumEntity, db.localAlbumEntity.id.equalsExp(db.localAlbumAssetEntity.albumId)),
    ])..where(db.localAlbumAssetEntity.assetId.equals(localAssetId));
    final rows = await query.map((row) => row.readTable(db.localAlbumEntity)).get();
    return [
      for (final album in rows)
        if (!isSystemAllAlbumRef(album.id, album.name)) album.name,
    ];
  };

  /// Returns the number of server albums the photo was added to.
  Future<int> addToMatchingAlbums(LocalAsset asset, String remoteAssetId) async {
    final localId = asset.localId;
    if (localId == null) {
      return 0;
    }
    var added = 0;
    try {
      final names = (await _localAlbumNames(localId)).toSet(); // a name is looked up once
      for (final name in names) {
        try {
          final albumId = await _findOwnAlbumByName(name);
          if (albumId != null && await _link(albumId, remoteAssetId, asset) > 0) {
            added++;
          }
        } catch (error) {
          _log.warning('Could not add $remoteAssetId to the album "$name": $error');
        }
      }
    } catch (error) {
      _log.warning('Could not look up the device albums of $localId: $error');
    }
    return added;
  }
}
