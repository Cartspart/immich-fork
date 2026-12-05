import 'dart:convert';

/// Name of the hidden server album whose description mirrors the exclusion list. The app never shows this album.
const String kExclusionAlbumName = 'Not backed up list (do not delete)';

const String _descriptionHeader =
    'Photo exclusion list written by the fork app (checksums only). Do not delete or edit this album.';

/// One photo that must not be backed up automatically.
class ExclusionEntry {
  /// Checksum of the file (same value Immich uses to match a phone photo with a server photo).
  final String checksum;
  final DateTime addedAt;

  /// Name of the phone album it was in when it was excluded (for display only).
  final String album;

  /// Install that excluded it (see [ExclusionState.deviceId]); empty for entries from before this was recorded.
  /// Only the install that excluded a photo may drop it because the photo is "missing from the phone", so a new
  /// phone without the photos never clears the list.
  final String device;

  const ExclusionEntry({required this.checksum, required this.addedAt, this.album = '', this.device = ''});

  ExclusionEntry withDevice(String device) =>
      ExclusionEntry(checksum: checksum, addedAt: addedAt, album: album, device: device);

  Map<String, Object> toJson() => {
    'c': checksum,
    't': addedAt.millisecondsSinceEpoch,
    'a': album,
    if (device.isNotEmpty) 'd': device,
  };

  static ExclusionEntry? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final c = json['c'];
    if (c is! String || c.isEmpty) {
      return null;
    }
    final t = json['t'];
    final a = json['a'];
    final d = json['d'];
    return ExclusionEntry(
      checksum: c,
      addedAt: DateTime.fromMillisecondsSinceEpoch(t is num ? t.toInt() : 0),
      album: a is String ? a : '',
      device: d is String ? d : '',
    );
  }
}

/// What is kept in the app's own settings table.
class ExclusionState {
  /// Whether the server copy of the list has been read at least once on this install.
  final bool initialized;

  /// Whether local changes still have to be written to the server copy.
  final bool dirty;

  /// Id of the hidden server album, once known.
  final String? albumId;

  /// Random id of this install, made once. Stored on the entries it excludes.
  final String? deviceId;
  final List<ExclusionEntry> entries;

  const ExclusionState({
    this.initialized = false,
    this.dirty = false,
    this.albumId,
    this.deviceId,
    this.entries = const [],
  });

  ExclusionState copyWith({
    bool? initialized,
    bool? dirty,
    String? albumId,
    String? deviceId,
    List<ExclusionEntry>? entries,
  }) => ExclusionState(
    initialized: initialized ?? this.initialized,
    dirty: dirty ?? this.dirty,
    albumId: albumId ?? this.albumId,
    deviceId: deviceId ?? this.deviceId,
    entries: entries ?? this.entries,
  );

  Set<String> get checksums => {for (final e in entries) e.checksum};

  Map<String, Object?> toJson() => {
    'v': 1,
    'initialized': initialized,
    'dirty': dirty,
    'albumId': albumId,
    'deviceId': deviceId,
    'items': [for (final e in entries) e.toJson()],
  };

  factory ExclusionState.fromJson(Object? json) {
    if (json is! Map) {
      return const ExclusionState();
    }
    final items = json['items'];
    return ExclusionState(
      initialized: json['initialized'] == true,
      dirty: json['dirty'] == true,
      albumId: json['albumId'] is String ? json['albumId'] as String : null,
      deviceId: json['deviceId'] is String ? json['deviceId'] as String : null,
      entries: items is List ? items.map(ExclusionEntry.fromJson).whereType<ExclusionEntry>().toList() : const [],
    );
  }
}

/// The text stored in the hidden album's description.
String encodeServerDescription(List<ExclusionEntry> entries) =>
    '$_descriptionHeader\n${jsonEncode({'v': 1, 'items': [for (final e in entries) e.toJson()]})}';

/// Reads a description written by [encodeServerDescription]; anything unreadable gives an empty list.
List<ExclusionEntry> decodeServerDescription(String? description) {
  if (description == null) {
    return const [];
  }
  final start = description.indexOf('{');
  if (start < 0) {
    return const [];
  }
  try {
    final json = jsonDecode(description.substring(start));
    final items = json is Map ? json['items'] : null;
    return items is List ? items.map(ExclusionEntry.fromJson).whereType<ExclusionEntry>().toList() : const [];
  } catch (_) {
    return const [];
  }
}
