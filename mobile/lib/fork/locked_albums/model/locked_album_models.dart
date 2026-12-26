import 'dart:convert';

/// Name of the hidden server album whose description mirrors the private albums. It carries no album names.
const String kLockedAlbumsMirrorName = 'Album Data (Do not delete)';

/// The name used by builds before this one. Such an album is found, renamed to the new name, and hidden meanwhile.
const String kLockedAlbumsLegacyMirrorName = 'Private index (do not delete)';
const String _descriptionHeader = 'Index data for the app. Safe to ignore, please do not edit.';

/// One album of the locked (private) folder.
///
/// Privacy rule: the album's **name is never stored here or on the server**. Only a random, meaningless [id] and the
/// checksums (hashes) of its photos are kept; names live in a separate, local-only setting.
/// The reserved id of the favorites list. It is stored like an album (same description, same sync) but is not shown as one.
const kLockedFavoritesId = 'favorites0000';

class LockedAlbum {
  final String id;
  final int createdMs;

  /// When photos were last added or removed (the "last modified" sort). Albums saved by older builds use [createdMs].
  final int modifiedMs;
  final Set<String> checksums;

  const LockedAlbum({required this.id, required this.createdMs, int? modifiedMs, this.checksums = const {}})
    : modifiedMs = modifiedMs ?? createdMs;

  /// The album with other photos. [nowMs] stamps "last modified" when the photos really changed.
  LockedAlbum withChecksums(Set<String> value, {int? nowMs}) {
    final changed = value.length != checksums.length || !value.containsAll(checksums);
    return LockedAlbum(
      id: id,
      createdMs: createdMs,
      modifiedMs: changed && nowMs != null ? nowMs : modifiedMs,
      checksums: value,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    't': createdMs,
    if (modifiedMs != createdMs) 'm': modifiedMs,
    'c': (checksums.toList()..sort()),
  };

  static LockedAlbum? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) {
      return null;
    }
    final c = json['c'];
    final created = json['t'] is num ? (json['t'] as num).toInt() : 0;
    return LockedAlbum(
      id: json['id'] as String,
      createdMs: created,
      modifiedMs: json['m'] is num ? (json['m'] as num).toInt() : created,
      checksums: c is List ? c.whereType<String>().toSet() : const {},
    );
  }
}

/// The local copy of everything, plus the bookkeeping of the server mirror.
class LockedAlbumsState {
  /// The server copy has been read (or found missing) once on this install.
  final bool initialized;

  /// There are local changes the server does not have yet.
  final bool dirty;
  final String? serverAlbumId;
  final List<LockedAlbum> albums;

  const LockedAlbumsState({this.initialized = false, this.dirty = false, this.serverAlbumId, this.albums = const []});

  LockedAlbumsState copyWith({bool? initialized, bool? dirty, String? serverAlbumId, List<LockedAlbum>? albums}) =>
      LockedAlbumsState(
        initialized: initialized ?? this.initialized,
        dirty: dirty ?? this.dirty,
        serverAlbumId: serverAlbumId ?? this.serverAlbumId,
        albums: albums ?? this.albums,
      );

  Map<String, Object?> toJson() => {
    'initialized': initialized,
    'dirty': dirty,
    'serverAlbumId': serverAlbumId,
    'albums': [for (final a in albums) a.toJson()],
  };

  factory LockedAlbumsState.fromJson(Object? json) {
    if (json is! Map) {
      return const LockedAlbumsState();
    }
    final list = json['albums'];
    return LockedAlbumsState(
      initialized: json['initialized'] == true,
      dirty: json['dirty'] == true,
      serverAlbumId: json['serverAlbumId'] is String ? json['serverAlbumId'] as String : null,
      albums: list is List ? list.map(LockedAlbum.fromJson).whereType<LockedAlbum>().toList() : const [],
    );
  }
}

/// [manual] keeps the order the user dragged the albums into (the order of the stored list).
enum LockedAlbumSortField { manual, modified, created, name, count }

class LockedAlbumSort {
  final LockedAlbumSortField field;
  final bool ascending;

  const LockedAlbumSort(this.field, this.ascending);

  static const LockedAlbumSort defaults = LockedAlbumSort(LockedAlbumSortField.created, false);

  Map<String, Object?> toJson() => {'field': field.name, 'asc': ascending};

  factory LockedAlbumSort.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    final field = LockedAlbumSortField.values.where((f) => f.name == json['field']);
    return LockedAlbumSort(field.isEmpty ? defaults.field : field.first, json['asc'] == true);
  }

  @override
  bool operator ==(Object other) => other is LockedAlbumSort && other.field == field && other.ascending == ascending;

  @override
  int get hashCode => Object.hash(field, ascending);
}

/// The text stored in the hidden album's description: ids, dates and photo hashes only, never a name.
String encodeLockedDescription(List<LockedAlbum> albums) =>
    '$_descriptionHeader\n${jsonEncode({'v': 1, 'albums': [for (final a in albums) a.toJson()]})}';

/// Reads a description written by [encodeLockedDescription]; anything unreadable gives an empty list.
List<LockedAlbum> decodeLockedDescription(String? description) {
  if (description == null) {
    return const [];
  }
  final start = description.indexOf('{');
  if (start < 0) {
    return const [];
  }
  try {
    final json = jsonDecode(description.substring(start));
    final list = json is Map ? json['albums'] : null;
    return list is List ? list.map(LockedAlbum.fromJson).whereType<LockedAlbum>().toList() : const [];
  } catch (_) {
    return const [];
  }
}
