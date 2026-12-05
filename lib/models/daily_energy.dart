/// One local calendar day's consumption for a channel, from the
/// `channel_daily_energy` RPC. [consumedKwh] is null when no reading was
/// recorded that day (device offline, or outside channel_history's
/// retention window).
class DailyEnergy {
  final DateTime day;
  final double? consumedKwh;

  const DailyEnergy({required this.day, required this.consumedKwh});

  factory DailyEnergy.fromMap(Map<String, dynamic> map) {
    final consumed = map['consumed_kwh'];
    return DailyEnergy(
      day: DateTime.parse(map['day'] as String),
      consumedKwh: consumed == null ? null : (consumed as num).toDouble(),
    );
  }
}

/// One hour's consumption (hour 0-23 of a local day) for a channel, from the
/// `channel_hourly_energy` RPC. [consumedKwh] is null when no reading was
/// recorded in that hour (device offline, a future hour of today, or outside
/// channel_history's retention window).
class HourlyEnergy {
  final int hour;
  final double? consumedKwh;

  const HourlyEnergy({required this.hour, required this.consumedKwh});

  factory HourlyEnergy.fromMap(Map<String, dynamic> map) {
    final consumed = map['consumed_kwh'];
    return HourlyEnergy(
      hour: (map['hour'] as num).toInt(),
      consumedKwh: consumed == null ? null : (consumed as num).toDouble(),
    );
  }
}

/// A Monday-to-Sunday week's consumption, summed from its [DailyEnergy] days.
class WeeklyEnergy {
  final DateTime weekStart;
  final double? consumedKwh;

  const WeeklyEnergy({required this.weekStart, required this.consumedKwh});

  /// Groups [days] into Monday-start weeks, newest first. A week's total is
  /// null only if none of its days have data.
  static List<WeeklyEnergy> fromDays(List<DailyEnergy> days) {
    final totals = <DateTime, double?>{};
    for (final d in days) {
      final date = DateTime(d.day.year, d.day.month, d.day.day);
      final monday = date.subtract(Duration(days: date.weekday - DateTime.monday));
      final key = DateTime(monday.year, monday.month, monday.day);
      final prev = totals[key];
      totals[key] = d.consumedKwh == null
          ? prev
          : (prev ?? 0) + d.consumedKwh!;
    }
    final weeks = totals.entries
        .map((e) => WeeklyEnergy(weekStart: e.key, consumedKwh: e.value))
        .toList()
      ..sort((a, b) => b.weekStart.compareTo(a.weekStart));
    return weeks;
  }
}
