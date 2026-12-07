/// Settings of the fork's network switching (stored with [NetworkSwitchPrefsStore]).
class NetworkSwitchPrefs {
  /// Re-check the server address when the phone's network changes while the app is open.
  final bool liveSwitch;

  /// Treat the local address as "home" whenever it answers, on any network, instead of only on the saved Wi-Fi name.
  /// Needs no location permission, but another network that happens to use the same address would also match.
  final bool detectByReachability;

  const NetworkSwitchPrefs({this.liveSwitch = true, this.detectByReachability = false});

  NetworkSwitchPrefs copyWith({bool? liveSwitch, bool? detectByReachability}) => NetworkSwitchPrefs(
    liveSwitch: liveSwitch ?? this.liveSwitch,
    detectByReachability: detectByReachability ?? this.detectByReachability,
  );

  static NetworkSwitchPrefs fromJson(Object? json) {
    if (json is! Map) {
      return const NetworkSwitchPrefs();
    }
    return NetworkSwitchPrefs(
      liveSwitch: json['liveSwitch'] is bool ? json['liveSwitch'] as bool : true,
      detectByReachability: json['detectByReachability'] == true,
    );
  }

  Map<String, Object?> toJson() => {'liveSwitch': liveSwitch, 'detectByReachability': detectByReachability};

  @override
  bool operator ==(Object other) =>
      other is NetworkSwitchPrefs &&
      other.liveSwitch == liveSwitch &&
      other.detectByReachability == detectByReachability;

  @override
  int get hashCode => Object.hash(liveSwitch, detectByReachability);
}
