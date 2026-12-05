import '../models/channel_reading.dart';
import '../models/device.dart';

/// Tracks which channels are above [thresholdA] across
/// successive `channels` snapshots and reports the ones that just crossed
/// it, so an alarm fires once per breach rather than on every update.
///
/// Shared by the Android foreground-service watch
/// (OvercurrentTaskHandler) and the in-app desktop watch
/// (DesktopOvercurrentAlarm).
class OvercurrentDetector {
  final Set<int> _breached = {};

  /// The device's configured limit (devices.current_limit_a, set from
  /// Settings) -- the same value the firmware trips at. Owners update it
  /// when the device row changes; it applies from the next [update].
  double thresholdA = kDefaultCurrentLimitA;

  /// True while at least one channel is still above the threshold.
  bool get anyBreached => _breached.isNotEmpty;

  /// Feeds a fresh snapshot; returns the readings that newly crossed the
  /// threshold in it (empty if none).
  List<ChannelReading> update(List<ChannelReading> readings) {
    final breachedNow = readings
        .where((r) => r.current > thresholdA)
        .map((r) => r.channelNumber)
        .toSet();
    // Evaluated eagerly (toList) before _breached is mutated below --
    // a lazy where() here would see the updated set and never match.
    final newlyBreached = readings
        .where((r) =>
            breachedNow.contains(r.channelNumber) && !_breached.contains(r.channelNumber))
        .toList();
    _breached
      ..clear()
      ..addAll(breachedNow);
    return newlyBreached;
  }

  void reset() => _breached.clear();
}
