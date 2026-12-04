/// What "delete" does to a photo that is both on the server and on this phone.
enum DualDeleteMode {
  /// Server trash and phone trash (what upstream does).
  both,

  /// Server trash only; the phone copy stays.
  serverOnly,

  /// Phone only; the server copy stays.
  deviceOnly,
}

/// Where the server stands on a photo (matched by checksum, for the signed-in user).
enum ServerPresence { none, trashed, live }

/// The one state every photo is in, derived from three facts (see FORK_CHANGES.md, "Photo state model").
enum PhotoState {
  /// On the phone in a backed-up album, not on the server yet: automatic backup will upload it.
  pendingUpload,

  /// On the phone and deliberately not on the server (on the exclusion list).
  notBackedUp,

  /// On the phone only, in an album that is not backed up.
  phoneOnly,

  /// On the phone and the server.
  synced,

  /// In the server trash (with or without a phone copy).
  inServerTrash,

  /// On the server only.
  serverOnly,

  /// Excluded although the server has a live copy: the exclusion is wrong and is removed by reconcile.
  invalid,

  /// Nowhere.
  gone,
}

/// A photo in the server trash whose phone copy is in a backed-up album. If the server copy vanishes without the app
/// restoring it, this photo is excluded from backup automatically.
class WatchItem {
  final String checksum;
  final String name;
  final String album;
  final DateTime since;

  const WatchItem({required this.checksum, required this.name, required this.album, required this.since});

  Map<String, Object> toJson() => {'c': checksum, 'n': name, 'a': album, 't': since.millisecondsSinceEpoch};

  static WatchItem? fromJson(Object? json) {
    if (json is! Map || json['c'] is! String) {
      return null;
    }
    final t = json['t'];
    return WatchItem(
      checksum: json['c'] as String,
      name: json['n'] is String ? json['n'] as String : '',
      album: json['a'] is String ? json['a'] as String : '',
      since: DateTime.fromMillisecondsSinceEpoch(t is num ? t.toInt() : 0),
    );
  }
}

/// Local-only bookkeeping (never sent to the server): the watched trash photos and the number of photos that were
/// excluded automatically and not yet announced inside the app.
class WatchState {
  final String? userId;
  final List<WatchItem> items;
  final int pendingNotice;

  const WatchState({this.userId, this.items = const [], this.pendingNotice = 0});

  WatchState copyWith({String? userId, List<WatchItem>? items, int? pendingNotice}) => WatchState(
    userId: userId ?? this.userId,
    items: items ?? this.items,
    pendingNotice: pendingNotice ?? this.pendingNotice,
  );

  Map<String, Object?> toJson() => {
    'v': 1,
    'userId': userId,
    'notice': pendingNotice,
    'items': [for (final i in items) i.toJson()],
  };

  factory WatchState.fromJson(Object? json) {
    if (json is! Map) {
      return const WatchState();
    }
    final items = json['items'];
    final notice = json['notice'];
    return WatchState(
      userId: json['userId'] is String ? json['userId'] as String : null,
      pendingNotice: notice is num ? notice.toInt() : 0,
      items: items is List ? items.map(WatchItem.fromJson).whereType<WatchItem>().toList() : const [],
    );
  }
}
