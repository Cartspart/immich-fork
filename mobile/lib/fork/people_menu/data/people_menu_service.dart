import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:http/http.dart' as http;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/people/asset_face.drift.dart';
import 'package:immich_mobile/data/db/main/table/people/person.drift.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/services/api.service.dart';

// FORK(people-menu): the people actions of the long-press menu. They call the same server routes as the web app, with
// the app's authenticated client, then mirror the change in the local database so the grid updates at once.

final peopleMenuServiceProvider = Provider((ref) => PeopleMenuService(ref.watch(driftProvider)));

class PeopleMenuService {
  final Drift _db;

  const PeopleMenuService(this._db);

  String get _base => Store.get(StoreKey.serverEndpoint);

  Map<String, String> get _jsonHeaders => {...ApiService.getRequestHeaders(), 'Content-Type': 'application/json'};

  Future<http.Response> _put(String path, Map<String, Object?> body) =>
      NetworkRepository.client.put(Uri.parse('$_base$path'), headers: _jsonHeaders, body: jsonEncode(body));

  Future<http.Response> _post(String path, Map<String, Object?> body) =>
      NetworkRepository.client.post(Uri.parse('$_base$path'), headers: _jsonHeaders, body: jsonEncode(body));

  void _check(http.Response res) {
    if (res.statusCode >= 300) throw 'The server answered ${res.statusCode}';
  }

  Future<void> _writeLocal(String id, PersonEntityCompanion values) =>
      (_db.update(_db.personEntity)..where((row) => row.id.equals(id))).write(values);

  Future<void> setFavorite(String id, bool value) async {
    _check(await _put('/people/$id', {'isFavorite': value}));
    await _writeLocal(id, PersonEntityCompanion(isFavorite: Value(value)));
  }

  Future<void> setHidden(String id, bool value) async {
    _check(await _put('/people/$id', {'isHidden': value}));
    await _writeLocal(id, PersonEntityCompanion(isHidden: Value(value)));
  }

  /// The person's picture becomes their face in [assetId] (what the web app's "Change feature photo" does).
  Future<void> setFeaturePhoto(String id, String assetId) async {
    _check(await _put('/people/$id', {'featureFaceAssetId': assetId}));
    await _writeLocal(id, PersonEntityCompanion(faceAssetId: Value(assetId), updatedAt: Value(DateTime.now())));
    // The server redraws the thumbnail in the background; bump the version again shortly so the new picture is fetched
    // even if the first request still got the old one.
    unawaited(
      Future<void>.delayed(
        const Duration(seconds: 4),
        () => _writeLocal(id, PersonEntityCompanion(updatedAt: Value(DateTime.now()))).catchError((_) {}),
      ),
    );
  }

  /// Merges [otherId] into [keepId] (the first id of the list is the one that survives and whose name wins).
  Future<void> merge(String keepId, String otherId) async {
    var res = await _post('/people/merge', {
      'ids': [keepId, otherId],
    });
    if (res.statusCode == 404) {
      // Older servers only have the per-person route.
      res = await _post('/people/$keepId/merge', {
        'ids': [otherId],
      });
    }
    _check(res);
    // Mirror it locally; the next sync confirms it.
    await (_db.update(_db.assetFaceEntity)..where((row) => row.personId.equals(otherId))).write(
      AssetFaceEntityCompanion(personId: Value(keepId)),
    );
    await (_db.delete(_db.personEntity)..where((row) => row.id.equals(otherId))).go();
  }

  /// The photos [personId] appears in, newest first, for the featured photo picker.
  Future<List<RemoteAsset>> photosOf(String personId, {int limit = 600}) {
    final faces = _db.assetFaceEntity.selectOnly()
      ..addColumns([_db.assetFaceEntity.assetId])
      ..where(
        _db.assetFaceEntity.personId.equals(personId) &
            _db.assetFaceEntity.isVisible.equals(true) &
            _db.assetFaceEntity.deletedAt.isNull(),
      );
    final query = _db.select(_db.remoteAssetEntity)
      ..where(
        (row) =>
            row.id.isInQuery(faces) &
            row.deletedAt.isNull() &
            row.visibility.equalsValue(AssetVisibility.timeline) &
            row.type.equalsValue(AssetType.image),
      )
      ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
      ..limit(limit);
    return query.map((row) => row.toDto()).get();
  }
}
