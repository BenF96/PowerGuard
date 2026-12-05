import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:powerguard_iot/models/daily_energy.dart';
import 'package:powerguard_iot/widgets/consumption_history_card.dart';

const _daily = [
  ConsumptionPeriod(label: 'Today', shortLabel: 'Today', kwh: 0.412, isCurrent: true),
  ConsumptionPeriod(label: 'Yesterday', shortLabel: 'Sat', kwh: 1.204),
  ConsumptionPeriod(label: 'Fri, Nov 27', shortLabel: 'Fri', kwh: 0.988),
  ConsumptionPeriod(label: 'Thu, Nov 26', shortLabel: 'Thu', kwh: null),
  ConsumptionPeriod(label: 'Wed, Nov 25', shortLabel: 'Wed', kwh: 1.5),
  ConsumptionPeriod(label: 'Tue, Nov 24', shortLabel: 'Tue', kwh: 0.75),
  ConsumptionPeriod(label: 'Mon, Nov 23', shortLabel: 'Mon', kwh: 1.1),
];

const _weekly = [
  ConsumptionPeriod(label: 'This week', shortLabel: 'Now', kwh: 3.2, isCurrent: true),
  ConsumptionPeriod(label: 'Nov 16 – Nov 22', shortLabel: 'Nov 16', kwh: 7.9),
  ConsumptionPeriod(label: 'Nov 9 – Nov 15', shortLabel: 'Nov 9', kwh: 8.4),
];

const _monthly = [
  ConsumptionPeriod(label: 'This month', shortLabel: 'Nov', kwh: 28.5, isCurrent: true),
  ConsumptionPeriod(label: 'October 2026', shortLabel: 'Oct', kwh: 31.2),
];

Future<void> _pump(WidgetTester tester, double width, {ThemeData? theme}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: const Scaffold(
      body: SingleChildScrollView(
        padding: EdgeInsets.all(24),
        child: ConsumptionHistoryCard(daily: _daily, weekly: _weekly, monthly: _monthly),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [320.0, 412.0, 1200.0]) {
    testWidgets('lays out without overflow at ${width.toInt()}px', (tester) async {
      await _pump(tester, width);
      expect(tester.takeException(), isNull);
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('Daily breakdown'), findsOneWidget);

      for (final view in ['Weekly', 'Monthly']) {
        await tester.tap(find.text(view));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('dark theme renders', (tester) async {
    await _pump(tester, 412, theme: ThemeData.dark());
    expect(tester.takeException(), isNull);
  });

  testWidgets('change compares the two latest complete periods', (tester) async {
    await _pump(tester, 412);
    // Yesterday 1.204 vs Fri 0.988 -> +21.9%, shown as +22%.
    expect(find.text('+22%'), findsWidgets);
    expect(find.text('Yesterday vs before'), findsOneWidget);
  });

  testWidgets('tapping a breakdown row selects that period', (tester) async {
    await _pump(tester, 412);
    await tester.tap(find.text('Wed, Nov 25').last);
    await tester.pumpAndSettle();
    expect(find.text('Complete'), findsNWidgets(2)); // legend + badge
    expect(find.text('Wed, Nov 25'), findsNWidgets(3)); // panel + row + peak caption
  });

  testWidgets('empty data shows the placeholder', (tester) async {
    tester.view.physicalSize = const Size(412, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: ConsumptionHistoryCard(daily: [], weekly: [], monthly: []),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('No readings recorded in this period yet.'), findsOneWidget);
  });

  group('hourly breakdown', () {
    final yesterday = DateTime(2026, 11, 28);
    final days = [
      ConsumptionPeriod(label: 'Yesterday', shortLabel: 'Sat', kwh: 1.2, day: yesterday),
      ConsumptionPeriod(label: 'Fri, Nov 27', shortLabel: 'Fri', kwh: 0.9, day: DateTime(2026, 11, 27)),
    ];
    // Readings 8 AM - 5 PM, busiest at 2 PM.
    final hours = [
      for (var h = 0; h < 24; h++)
        HourlyEnergy(
          hour: h,
          consumedKwh: h >= 8 && h <= 17 ? (h == 14 ? 0.3 : 0.1) : null,
        ),
    ];

    Future<List<DateTime>> pumpHourly(
      WidgetTester tester,
      Future<List<HourlyEnergy>> Function(DateTime) load, {
      double width = 412,
    }) async {
      final requested = <DateTime>[];
      tester.view.physicalSize = Size(width, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ConsumptionHistoryCard(
              daily: days,
              weekly: _weekly,
              monthly: _monthly,
              loadHourly: (day) {
                requested.add(day);
                return load(day);
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return requested;
    }

    testWidgets('shows the selected day by hour, peak hour selected', (tester) async {
      final requested = await pumpHourly(tester, (_) async => hours);
      expect(tester.takeException(), isNull);
      expect(requested, [yesterday]);
      expect(find.text('Hourly breakdown'), findsOneWidget);
      expect(find.textContaining('Peak 2 PM (0.300 kWh)'), findsOneWidget);
      // Selected-hour summary: 0.3 of 1.2 kWh = 25%, 300 W average.
      expect(find.text('0.300 kWh · 25.0% of the day · avg 300 W'), findsOneWidget);
      // 10 hours with data, collapsed to 6 rows.
      expect(find.text('Show all 10 hours'), findsOneWidget);
    });

    testWidgets('expands to every hour and selects a tapped row', (tester) async {
      await pumpHourly(tester, (_) async => hours);
      await tester.tap(find.text('Show all 10 hours'));
      await tester.pumpAndSettle();
      expect(find.text('8 AM – 9 AM'), findsOneWidget);
      expect(find.text('5 PM – 6 PM'), findsOneWidget);

      await tester.tap(find.text('8 AM – 9 AM'));
      await tester.pumpAndSettle();
      expect(find.text('8 AM – 9 AM'), findsNWidgets(2)); // summary + row
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a narrow phone', (tester) async {
      await pumpHourly(tester, (_) async => hours, width: 320);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Show all 10 hours'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a past day is loaded once and then cached', (tester) async {
      final requested = await pumpHourly(tester, (_) async => hours);
      await tester.tap(find.text('Fri, Nov 27').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yesterday').last);
      await tester.pumpAndSettle();
      expect(requested, [yesterday, DateTime(2026, 11, 27)]);
    });

    testWidgets('a failed load offers a retry', (tester) async {
      var fail = true;
      await pumpHourly(tester, (_) async {
        if (fail) throw Exception('offline');
        return hours;
      });
      expect(find.text('Could not load the hourly breakdown.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Peak 2 PM'), findsOneWidget);
    });
  });
}
