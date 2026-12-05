import 'package:flutter_test/flutter_test.dart';
import 'package:powerguard_iot/models/daily_energy.dart';

void main() {
  group('WeeklyEnergy.fromDays', () {
    // 2026-11-30 is a Monday.
    DailyEnergy day(int d, double? kwh) =>
        DailyEnergy(day: DateTime(2026, 11, d), consumedKwh: kwh);

    test('groups into Monday-start weeks, newest first', () {
      final weeks = WeeklyEnergy.fromDays([
        DailyEnergy(day: DateTime(2026, 12, 1), consumedKwh: 1.0),
        day(30, 0.5),
        day(29, 2.0), // Sunday -> previous week
        day(23, 1.0), // Monday of previous week
      ]);
      expect(weeks.length, 2);
      expect(weeks[0].weekStart, DateTime(2026, 11, 30));
      expect(weeks[0].consumedKwh, closeTo(1.5, 1e-9));
      expect(weeks[1].weekStart, DateTime(2026, 11, 23));
      expect(weeks[1].consumedKwh, closeTo(3.0, 1e-9));
    });

    test('a week with no data stays null, missing days are skipped', () {
      final weeks = WeeklyEnergy.fromDays([day(24, null), day(25, null), day(26, 0.2), day(17, null)]);
      expect(weeks[0].consumedKwh, closeTo(0.2, 1e-9));
      expect(weeks[1].consumedKwh, isNull);
    });
  });

  test('DailyEnergy.fromMap parses a null total', () {
    final d = DailyEnergy.fromMap({'day': '2026-11-29', 'consumed_kwh': null});
    expect(d.day, DateTime(2026, 11, 29));
    expect(d.consumedKwh, isNull);
  });
}
