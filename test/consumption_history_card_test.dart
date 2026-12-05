import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
      expect(find.text('Breakdown'), findsOneWidget);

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

  testWidgets('change is the standard percentage of the earlier value', (tester) async {
    tester.view.physicalSize = const Size(412, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ConsumptionHistoryCard(
            daily: [
              ConsumptionPeriod(label: 'Today', shortLabel: 'Today', kwh: 0.1, isCurrent: true),
              // 0.5 -> 1.5 kWh: +1.0 of 0.5 = +200% (three times as much).
              ConsumptionPeriod(label: 'Yesterday', shortLabel: 'Sat', kwh: 1.5),
              ConsumptionPeriod(label: 'Fri, Nov 27', shortLabel: 'Fri', kwh: 0.5),
              // 1.0 -> 0.5 kWh: -0.5 of 1.0 = -50%.
              ConsumptionPeriod(label: 'Thu, Nov 26', shortLabel: 'Thu', kwh: 1.0),
            ],
            weekly: _weekly,
            monthly: _monthly,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('+200%'), findsWidgets);
    expect(find.text('−50%'), findsWidgets);
  });
}
