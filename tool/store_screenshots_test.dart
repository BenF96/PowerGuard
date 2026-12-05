// Renders the real app pages with sample data and saves them as PNGs for the
// Play Store listing. Not part of the normal test suite; run explicitly:
//
//   flutter test tool/store_screenshots_test.dart
//
// Output: store_listing/raw/*.png
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:powerguard_iot/models/channel_history_entry.dart';
import 'package:powerguard_iot/models/channel_monthly_energy.dart';
import 'package:powerguard_iot/models/channel_reading.dart';
import 'package:powerguard_iot/models/daily_energy.dart';
import 'package:powerguard_iot/models/device.dart';
import 'package:powerguard_iot/models/off_log.dart';
import 'package:powerguard_iot/models/off_schedule.dart';
import 'package:powerguard_iot/pages/channel_details_page.dart';
import 'package:powerguard_iot/pages/root_shell.dart';
import 'package:powerguard_iot/services/dashboard_layout_controller.dart';
import 'package:powerguard_iot/services/realtime_alert_service.dart';
import 'package:powerguard_iot/services/supabase_service.dart';
import 'package:powerguard_iot/services/theme_controller.dart';
import 'package:powerguard_iot/theme/app_theme.dart';

const _deviceId = 'demo-device';
const _logical = Size(400, 820);
const _dpr = 3.0;

// ---------------------------------------------------------------------------
// Sample data
// ---------------------------------------------------------------------------

final _now = DateTime.now();

final _device = Device(
  id: _deviceId,
  deviceName: 'PowerGuard Lab Panel',
  status: 'online',
  lastSeen: _now,
  firmwareVersion: '1.4.0',
);

ChannelReading _reading(int ch, double v, double a, double w, double kwh, double pf,
        {String status = 'ON'}) =>
    ChannelReading(
      id: 'ch$ch',
      deviceId: _deviceId,
      channelNumber: ch,
      voltage: v,
      current: a,
      power: w,
      energy: kwh,
      frequency: 60.0,
      powerFactor: pf,
      breakerStatus: status,
      updatedAt: _now,
    );

final _channels = [
  _reading(1, 228.6, 0.42, 91.2, 18.42, 0.95),
  _reading(2, 229.1, 0.65, 141.8, 27.96, 0.95),
  _reading(3, 0, 0, 0, 0, 0, status: 'OFF'),
  _reading(4, 228.9, 0.31, 66.4, 11.27, 0.94),
];

List<ChannelHistoryEntry> _history(int ch) {
  final base = {1: 0.42, 2: 0.65, 3: 0.5, 4: 0.31}[ch]!;
  final endKwh = {1: 18.42, 2: 27.96, 3: 9.10, 4: 11.27}[ch]!;
  final rnd = Random(ch);
  var drift = 0.0;
  return List.generate(100, (i) {
    drift = drift * 0.8 + (rnd.nextDouble() - 0.5) * 0.04;
    final a = base * (1 + 0.12 * sin(i / 9) + 0.06 * sin(i / 3.3)) + drift;
    return ChannelHistoryEntry(
      id: 'h$ch-$i',
      deviceId: _deviceId,
      channelNumber: ch,
      voltage: 228 + rnd.nextDouble() * 2,
      current: a,
      power: a * 229 * 0.95,
      energy: endKwh - (99 - i) * 0.004,
      frequency: 60.0,
      powerFactor: 0.95,
      breakerStatus: 'ON',
      recordedAt: _now.subtract(Duration(minutes: (99 - i) * 2)),
    );
  });
}

List<DailyEnergy> _daily(int ch, int days) {
  final rnd = Random(ch * 31);
  final today = DateTime(_now.year, _now.month, _now.day);
  return List.generate(days, (i) {
    final day = today.subtract(Duration(days: days - 1 - i));
    final weekend = day.weekday >= DateTime.saturday;
    final full = (weekend ? 0.45 : 1.35) + rnd.nextDouble() * 0.5;
    // Today is still in progress.
    final kwh = i == days - 1 ? full * _now.hour / 24 : full;
    return DailyEnergy(day: day, consumedKwh: double.parse(kwh.toStringAsFixed(2)));
  }).reversed.toList();
}

List<ChannelMonthlyEnergy> _monthly(int ch) => List.generate(5, (i) {
      final m = DateTime(_now.year, _now.month - 1 - i);
      final used = 26.0 + (i * 3.7 + ch * 2.1) % 9;
      return ChannelMonthlyEnergy(
        id: 'm$ch-$i',
        deviceId: _deviceId,
        channelNumber: ch,
        month: m,
        startEnergy: 0,
        endEnergy: used,
        consumedKwh: used,
      );
    });

OffLog _log(int ch, String reason, Duration ago, double v, double a, {String? by}) => OffLog(
      id: '$ch-$reason-${ago.inMinutes}',
      deviceId: _deviceId,
      channel: ch,
      reason: reason,
      voltage: v,
      current: a,
      power: double.parse((v * a * 0.95).toStringAsFixed(1)),
      timestamp: _now.subtract(ago),
      triggeredBy: by,
    );

final _logs = [
  _log(3, 'Overcurrent', const Duration(minutes: 12), 228.4, 1.27, by: 'device'),
  _log(2, 'Turned On', const Duration(hours: 1, minutes: 5), 229.0, 0.0),
  _log(4, 'Manual Off', const Duration(hours: 3, minutes: 40), 228.7, 0.33, by: 'admin'),
  _log(1, 'Scheduled Off', const Duration(hours: 15), 229.3, 0.44, by: 'schedule'),
  _log(2, 'Scheduled Off', const Duration(hours: 15), 229.3, 0.61, by: 'schedule'),
  _log(4, 'Scheduled Off', const Duration(hours: 15), 229.2, 0.30, by: 'schedule'),
  _log(1, 'Turned On', const Duration(hours: 24), 228.8, 0.0),
];

OffSchedule _sched(String id, int ch, List<String> days, int h, int m, bool on) => OffSchedule(
      id: id,
      deviceId: _deviceId,
      channel: ch,
      days: days,
      offTime: TimeOfDay(hour: h, minute: m),
      enabled: on,
    );

const _weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI'];
final _schedules = [
  _sched('s1', 1, _weekdays, 18, 0, true),
  _sched('s2', 2, _weekdays, 18, 0, true),
  _sched('s3', 3, ['SAT'], 12, 30, false),
  _sched('s4', 4, const ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'], 22, 0, true),
];

// ---------------------------------------------------------------------------
// Fakes
// ---------------------------------------------------------------------------

class _FakeService implements SupabaseService {
  @override
  bool get isAuthenticated => true;
  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();
  @override
  User? get currentUser => null;
  @override
  Stream<List<Device>> devicesStream() => Stream.value([_device]);
  @override
  Stream<List<ChannelReading>> channelsStream() => Stream.value(_channels);
  @override
  Stream<List<ChannelHistoryEntry>> channelHistoryStream(int channelNumber, {int limit = 100}) =>
      Stream.value(_history(channelNumber));
  @override
  Future<double?> monthStartEnergy(int channelNumber) async =>
      {1: 18.42, 2: 27.96, 3: 9.10, 4: 11.27}[channelNumber]! - 21.6;
  @override
  Future<List<DailyEnergy>> dailyEnergy(int channelNumber, {int days = 7}) async =>
      _daily(channelNumber, days);
  @override
  Stream<List<ChannelMonthlyEnergy>> monthlyEnergyStream(int channelNumber, {int limit = 12}) =>
      Stream.value(_monthly(channelNumber));
  @override
  Stream<List<OffSchedule>> schedulesStream() => Stream.value(_schedules);
  @override
  Stream<List<OffLog>> offLogsStream() => Stream.value(_logs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAlerts implements RealtimeAlertService {
  @override
  Stream<AppAlert> get alerts => const Stream.empty();
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

Future<void> _loadFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<ByteData> bytes(String f) async =>
      ByteData.sublistView(await File('$dir/$f').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf',
                   'roboto-light.ttf', 'roboto-black.ttf']) {
    roboto.addFont(bytes(f));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')..addFont(bytes('materialicons-regular.otf'));
  await icons.load();
}

final _boundaryKey = GlobalKey();
final _navKey = GlobalKey<NavigatorState>();

Widget _app(Brightness brightness) {
  final theme = ThemeController();
  return MultiProvider(
    providers: [
      Provider<SupabaseService>.value(value: _FakeService()),
      ChangeNotifierProvider<ThemeController>.value(value: theme),
      ChangeNotifierProvider<DashboardLayoutController>.value(value: DashboardLayoutController()),
      Provider<RealtimeAlertService>.value(value: _FakeAlerts()),
      StreamProvider<List<Device>>(create: (c) => c.read<SupabaseService>().devicesStream(), initialData: const []),
      StreamProvider<List<ChannelReading>>(create: (c) => c.read<SupabaseService>().channelsStream(), initialData: const []),
      StreamProvider<List<OffSchedule>>(create: (c) => c.read<SupabaseService>().schedulesStream(), initialData: const []),
      StreamProvider<List<OffLog>>(create: (c) => c.read<SupabaseService>().offLogsStream(), initialData: const []),
    ],
    child: RepaintBoundary(
      key: _boundaryKey,
      child: MaterialApp(
        navigatorKey: _navKey,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(theme.accentColor, cardRadius: theme.cardRadius, visualDensity: theme.visualDensity),
        darkTheme: AppTheme.dark(theme.accentColor, cardRadius: theme.cardRadius,
            trueBlack: theme.useTrueBlack, visualDensity: theme.visualDensity),
        themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        home: const RootShell(),
      ),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  await _settle(tester);
  await tester.runAsync(() async {
    final boundary = _boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: _dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('store_listing/raw/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
  });
}

void main() {
  const theme = String.fromEnvironment('THEME', defaultValue: 'dark');
  final brightness = theme == 'light' ? Brightness.light : Brightness.dark;

  testWidgets('store screenshots', (tester) async {
    debugDisableShadows = false;
    // The desktop overcurrent alarm creates audio players; answer every
    // audioplayers channel (including per-player ones) with "success".
    final ok = const StandardMethodCodec().encodeSuccessEnvelope(null);
    tester.binding.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) {
      if (channel.startsWith('xyz.luan/audioplayers')) return Future.value(ok);
      return handler?.call(message);
    };
    addTearDown(() => tester.binding.defaultBinaryMessenger.allMessagesHandler = null);
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = _logical * _dpr;
    tester.view.devicePixelRatio = _dpr;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(brightness));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await _capture(tester, '1_dashboard');

    _navKey.currentState!.push(MaterialPageRoute(
      builder: (_) => const ChannelDetailsPage(channelNumber: 2),
    ));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await _capture(tester, '2_channel_details');

    final scrollable = find.byType(Scrollable).first;
    await tester.drag(scrollable, const Offset(0, -600));
    await _capture(tester, '2b_channel_details_scrolled');

    _navKey.currentState!.pop();
    await _settle(tester);

    await tester.tap(find.text('History').last);
    await _capture(tester, '3_history');

    await tester.tap(find.text('Schedules').last);
    await _capture(tester, '4_schedules');

    // Drop the tree so periodic timers are cancelled before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
    debugDisableShadows = true;
  });
}
