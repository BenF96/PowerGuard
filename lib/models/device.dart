/// Used until the device row has a limit (matches the column default).
const double kDefaultCurrentLimitA = 1.0;

/// Bounds the Settings page allows (the DB check is > 0 and <= 100).
const double kMinCurrentLimitA = 0.1;
const double kMaxCurrentLimitA = 100.0;

/// Formats an amp limit without trailing zeros: 1 -> "1", 2.5 -> "2.5".
String formatAmps(double a) {
  final s = a.toStringAsFixed(2);
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}

class Device {
  final String id;
  final String deviceName;
  final String status;
  final DateTime? lastSeen;
  final String? firmwareVersion;

  /// Overcurrent trip threshold in amps, set from Settings. The firmware
  /// trips the breaker above it and the app's alarm uses the same value.
  final double currentLimitA;

  const Device({
    required this.id,
    required this.deviceName,
    required this.status,
    this.lastSeen,
    this.firmwareVersion,
    this.currentLimitA = kDefaultCurrentLimitA,
  });

  /// The ESP32 only ever writes status: "online" (on boot and on each
  /// heartbeat) -- it has no way to mark itself offline when it drops off
  /// the network. So "online" is only trustworthy if a heartbeat also
  /// landed recently. The firmware's cloud task sends one every
  /// kHeartbeatMs (10s, esp32_firmware/include/config.h); 35s allows a few
  /// slow or retried requests before calling the device offline. Keep
  /// kHeartbeatMs well under this. Matches the server-side pg_cron job in
  /// supabase/migrations/20260907000000_offline_staleness.sql, which also
  /// flips `status` to 'offline' at this threshold so it's enforced even
  /// with no client connected.
  static const _staleAfter = Duration(seconds: 35);

  bool get isOnline {
    if (status != 'online' || lastSeen == null) return false;
    return DateTime.now().difference(lastSeen!) < _staleAfter;
  }

  factory Device.fromMap(Map<String, dynamic> map) {
    return Device(
      id: map['id'] as String,
      deviceName: map['device_name'] as String? ?? 'PowerGuard Device',
      status: map['status'] as String? ?? 'offline',
      lastSeen: map['last_seen'] == null
          ? null
          : DateTime.parse(map['last_seen'] as String),
      firmwareVersion: map['firmware_version'] as String?,
      currentLimitA:
          (map['current_limit_a'] as num?)?.toDouble() ?? kDefaultCurrentLimitA,
    );
  }
}
