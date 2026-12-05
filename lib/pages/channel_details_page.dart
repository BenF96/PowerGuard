import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/channel_history_entry.dart';
import '../models/channel_monthly_energy.dart';
import '../models/channel_reading.dart';
import '../models/daily_energy.dart';
import '../models/device.dart';
import '../models/off_log.dart';
import '../services/device_online_debouncer.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import '../theme/design_tokens.dart';
import '../widgets/analog_gauge.dart';
import '../widgets/consumption_history_card.dart';
import '../widgets/elevated_metric_card.dart';
import '../widgets/off_confirmation_dialog.dart';
import '../widgets/sparkline_chart.dart';
import '../widgets/status_chip.dart';
import 'history_page.dart' show reasonColor, reasonIcon, reasonLabel;

/// At or above this width the details page splits into two columns.
const double kDetailsTwoColumnBreakpoint = 1000;

class ChannelDetailsPage extends StatefulWidget {
  const ChannelDetailsPage({
    super.key,
    required this.channelNumber,
  });

  final int channelNumber;

  @override
  State<ChannelDetailsPage> createState() => _ChannelDetailsPageState();
}

class _ChannelDetailsPageState extends State<ChannelDetailsPage> {
  /// Weekly view shows this many weeks (current one included).
  static const _weeksShown = 8;
  static const _recentShown = 5;

  /// Which events Recent History lists: all, only ON or only OFF.
  _RecentFilter _recentFilter = _RecentFilter.all;
  static const _daysShown = 7;

  List<DailyEnergy> _dailyEnergy = [];
  bool _dailyEnergyLoaded = false;
  bool _dailyEnergyFailed = false;
  Timer? _energyTimer;
  List<ChannelHistoryEntry> _historyPoints = [];
  List<ChannelMonthlyEnergy> _monthlyHistory = [];
  double? _monthStartEnergy;
  StreamSubscription<List<ChannelHistoryEntry>>? _historySub;
  StreamSubscription<List<ChannelMonthlyEnergy>>? _monthlyHistorySub;
  Timer? _ticker;
  final _onlineDebouncer = DeviceOnlineDebouncer();

  @override
  void initState() {
    super.initState();
    final service = context.read<SupabaseService>();
    _historySub = service.channelHistoryStream(widget.channelNumber).listen((points) {
      if (mounted) setState(() => _historyPoints = points);
    });
    _monthlyHistorySub = service.monthlyEnergyStream(widget.channelNumber).listen((months) {
      if (mounted) setState(() => _monthlyHistory = months);
    });
    service.monthStartEnergy(widget.channelNumber).then((value) {
      if (mounted) setState(() => _monthStartEnergy = value);
    });
    // Today's (and this week's) total keeps growing, so re-query once a
    // minute -- the RPC is a couple of index seeks per day, so this is cheap.
    _loadDailyEnergy();
    _energyTimer = Timer.periodic(const Duration(minutes: 1), (_) => _loadDailyEnergy());
    // Device.isOnline depends on wall-clock time, not just on new readings
    // arriving, so re-check on a timer to zero the meter once the device
    // goes stale -- same as the dashboard's channel grid. DeviceOnlineDebouncer
    // needs this to tick faster than isOnline's own staleness window to
    // confirm an offline flip promptly.
    _ticker = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _historySub?.cancel();
    _monthlyHistorySub?.cancel();
    _ticker?.cancel();
    _energyTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadDailyEnergy() async {
    // Enough days to cover _weeksShown whole Monday-start weeks, the current
    // (partial) one included.
    final days = (_weeksShown - 1) * 7 + DateTime.now().weekday;
    try {
      final result = await context
          .read<SupabaseService>()
          .dailyEnergy(widget.channelNumber, days: days);
      if (!mounted) return;
      setState(() {
        _dailyEnergy = result;
        _dailyEnergyLoaded = true;
        _dailyEnergyFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _dailyEnergyLoaded = true;
        _dailyEnergyFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final readings = context.watch<List<ChannelReading>>();
    final rawReading = readings.firstWhere(
      (r) => r.channelNumber == widget.channelNumber,
      orElse: () => ChannelReading(
        id: 'placeholder-${widget.channelNumber}',
        deviceId: 'unknown',
        channelNumber: widget.channelNumber,
        voltage: 0.0,
        current: 0.0,
        power: 0.0,
        energy: 0.0,
        frequency: 0.0,
        powerFactor: 1.0,
        breakerStatus: 'OFF',
        updatedAt: DateTime.now(),
      ),
    );

    // Single-device app for now, same assumption channelsStream() makes.
    final devices = context.watch<List<Device>>();
    final isOnline = _onlineDebouncer.update(devices.isEmpty ? null : devices.first);
    // Same as the dashboard's channel grid: zero the meter values whenever
    // the device is offline OR this channel's own breaker is OFF, so a
    // computer that's off never shows stale/leftover live values just
    // because the ESP32 itself is still online.
    final reading =
        (!isOnline || rawReading.isOff) ? rawReading.zeroed() : rawReading;

    final offLogs = context.watch<List<OffLog>>().where(
      (l) => l.channel == widget.channelNumber,
    ).toList();

    // energy is the PZEM's cumulative kWh register, so this month's usage
    // is just how much it's climbed since the first reading this month.
    final latestEnergy =
        _historyPoints.isEmpty ? null : _historyPoints.last.energy;
    final rawMonthKwh = (latestEnergy != null && _monthStartEnergy != null)
        ? latestEnergy - _monthStartEnergy!
        : null;
    // A negative delta means the PZEM's energy register was reset
    // mid-month (e.g. power-cycled) -- the baseline no longer applies.
    final monthKwh = (rawMonthKwh != null && rawMonthKwh >= 0) ? rawMonthKwh : null;

    final isOff = reading.isOff;

    return Scaffold(
      appBar: AppBar(
        title: Text('Computer ${widget.channelNumber} Details'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {}, // Handled by stream
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          const gap = SizedBox(height: DesignTokens.spacingLarge);
          final offButton = ElevatedButton.icon(
            onPressed: !reading.canTurnOff ? null : () => _confirmOff(context, reading),
            icon: const Icon(Icons.power_settings_new),
            label: Text(!isOff && !reading.hasLiveData ? 'NO DATA' : 'TURN OFF'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(
                vertical: DesignTokens.spacingMedium
              ),
            ),
          );
          final live = [
            _buildHeader(context, reading, isOnline),
            gap,
            _buildMainGauges(context, reading),
            gap,
            _buildTrendSection(context, _historyPoints, monthKwh),
          ];
          final history = _buildConsumptionHistory(context, monthKwh);
          final details = [
            _buildTechnicalSpecs(context, reading),
            gap,
            _buildRecentHistory(context, offLogs),
            const SizedBox(height: DesignTokens.spacingXLarge),
            offButton,
          ];

          // Wide windows (desktop): live readings and controls on the left,
          // the consumption history beside them instead of far below.
          if (constraints.maxWidth >= kDetailsTwoColumnBreakpoint) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(DesignTokens.spacingLarge),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [...live, gap, ...details],
                        ),
                      ),
                      const SizedBox(width: DesignTokens.spacingLarge),
                      Expanded(flex: 6, child: history),
                    ],
                  ),
                ),
              ),
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(DesignTokens.spacingLarge),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [...live, gap, history, gap, ...details],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ChannelReading reading, bool isOnline) {
    final isOff = reading.isOff;
    // The breaker status is frozen at whatever it last reported once the
    // device stops checking in, so it can't be trusted as the real status --
    // show OFFLINE instead, same as the dashboard's channel cards.
    final statusLabel = !isOnline ? 'OFFLINE' : (isOff ? 'OFF' : 'ON');
    final statusColor = !isOnline
        ? AppColors.danger
        : (isOff ? AppColors.danger : AppColors.success);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Status: $statusLabel',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Last updated: ${[reading.updatedAt.hour, reading.updatedAt.minute, reading.updatedAt.second].map((v) => v.toString().padLeft(2, '0')).join(':')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        StatusChip(
          label: statusLabel,
          color: statusColor,
        ),
      ],
    );
  }

  Widget _buildMainGauges(BuildContext context, ChannelReading reading) {
    return Row(
      children: [
        Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(DesignTokens.spacingMedium),
              child: AnalogGauge(
                value: reading.voltage,
                min: 0,
                max: 300,
                label: 'Voltage',
                unit: 'V',
                color: AppColors.primary,
              ),
            ),
          ),
        ),
        const SizedBox(width: DesignTokens.spacingSmall),
        Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(DesignTokens.spacingMedium),
              child: AnalogGauge(
                value: reading.current,
                min: 0,
                max: 32,
                label: 'Current',
                unit: 'A',
                color: AppColors.warning,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTrendSection(
    BuildContext context,
    List<ChannelHistoryEntry> historyPoints,
    double? monthKwh,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacingMedium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Power Consumption Trend (W)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: DesignTokens.spacingSmall),
                Text(
                  monthKwh == null
                      ? 'This month: —'
                      : 'This month: ${monthKwh.toStringAsFixed(2)} kWh',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.right,
                ),
              ],
            ),
            const SizedBox(height: DesignTokens.spacingMedium),
            SizedBox(
              height: 120,
              child: SparklineChart(
                data: historyPoints.map((p) => p.power).toList(),
                color: AppColors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds the Daily / Weekly / Monthly period lists for
  /// [ConsumptionHistoryCard]:
  ///  * Daily: last 7 days, and Weekly: last 8 Monday-start weeks, both from
  ///    the channel_daily_energy RPC (refreshed by _energyTimer, so today and
  ///    this week keep growing).
  ///  * Monthly: this month live ([monthKwh], from channel_history) plus past
  ///    months archived by the archive-monthly-energy cron job, which survive
  ///    channel_history's 3-month retention pruning.
  Widget _buildConsumptionHistory(BuildContext context, double? monthKwh) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayFormat = DateFormat('EEE, MMM d');
    final weekdayFormat = DateFormat('EEE');
    final rangeFormat = DateFormat('MMM d');
    final monthFormat = DateFormat('MMMM yyyy');
    final shortMonthFormat = DateFormat('MMM');

    final daily = _dailyEnergy.take(_daysShown).map((d) {
      final day = DateTime(d.day.year, d.day.month, d.day.day);
      final diff = today.difference(day).inDays;
      return ConsumptionPeriod(
        label: diff == 0
            ? 'Today'
            : diff == 1
                ? 'Yesterday'
                : dayFormat.format(day),
        shortLabel: diff == 0 ? 'Today' : weekdayFormat.format(day),
        kwh: d.consumedKwh,
        isCurrent: diff == 0,
      );
    }).toList();

    final weekly = WeeklyEnergy.fromDays(_dailyEnergy).take(_weeksShown).map((w) {
      final end = w.weekStart.add(const Duration(days: 6));
      final isThisWeek = !today.isBefore(w.weekStart) && !today.isAfter(end);
      return ConsumptionPeriod(
        label: isThisWeek
            ? 'This week'
            : '${rangeFormat.format(w.weekStart)} – ${rangeFormat.format(end)}',
        shortLabel: isThisWeek ? 'Now' : rangeFormat.format(w.weekStart),
        kwh: w.consumedKwh,
        isCurrent: isThisWeek,
      );
    }).toList();

    final monthly = [
      ConsumptionPeriod(
        label: 'This month',
        shortLabel: shortMonthFormat.format(now),
        kwh: monthKwh,
        isCurrent: true,
      ),
      for (final m in _monthlyHistory)
        if (!(m.month.year == now.year && m.month.month == now.month))
          ConsumptionPeriod(
            label: monthFormat.format(m.month),
            shortLabel: shortMonthFormat.format(m.month),
            kwh: m.consumedKwh,
          ),
    ];

    return ConsumptionHistoryCard(
      daily: daily,
      weekly: weekly,
      monthly: monthly,
      dailyLoading: !_dailyEnergyLoaded,
      dailyFailed: _dailyEnergyFailed,
    );
  }

  Widget _buildTechnicalSpecs(BuildContext context, ChannelReading reading) {
    final metrics = [
      ElevatedMetricCard(
        label: 'Active Power',
        value: '${reading.power.toStringAsFixed(1)} W',
        color: AppColors.primary,
      ),
      ElevatedMetricCard(
        label: 'Total Energy',
        value: '${reading.energy.toStringAsFixed(2)} kWh',
        color: Colors.green,
      ),
      ElevatedMetricCard(
        label: 'Frequency',
        value: '${reading.frequency.toStringAsFixed(1)} Hz',
        color: Colors.orange,
      ),
      ElevatedMetricCard(
        label: 'Power Factor',
        value: reading.powerFactor.toStringAsFixed(2),
        color: Colors.purple,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Advanced Metrics',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: DesignTokens.spacingSmall),
        // Sized from the space this section actually gets (a column of a
        // desktop window, not the whole screen width).
        LayoutBuilder(
          builder: (context, constraints) {
            const spacing = DesignTokens.spacingSmall;
            final perRow = constraints.maxWidth >= 640 ? 4 : 2;
            final width = (constraints.maxWidth - spacing * (perRow - 1)) / perRow;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final m in metrics) SizedBox(width: width, child: m),
              ],
            );
          },
        ),
      ],
    );
  }

  /// This channel's latest on/off events, newest first: ON (breaker came
  /// back on) as well as every kind of OFF (Manual, Scheduled, Overcurrent,
  /// Turned Off), with an All / ON / OFF filter like the History page.
  Widget _buildRecentHistory(BuildContext context, List<OffLog> logs) {
    final theme = Theme.of(context);
    final filtered = logs.where((log) => switch (_recentFilter) {
          _RecentFilter.all => true,
          _RecentFilter.on => log.isOnEvent,
          _RecentFilter.off => !log.isOnEvent,
        });
    final timeFormat = DateFormat('MMM d · h:mm a');
    final emptyText = switch (_recentFilter) {
      _RecentFilter.all => 'No on/off events recorded for this channel.',
      _RecentFilter.on => 'No ON events recorded for this channel.',
      _RecentFilter.off => 'No OFF events recorded for this channel.',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Recent History', style: theme.textTheme.titleMedium),
            ),
            SegmentedButton<_RecentFilter>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(value: _RecentFilter.all, label: Text('All')),
                ButtonSegment(value: _RecentFilter.on, label: Text('ON')),
                ButtonSegment(value: _RecentFilter.off, label: Text('OFF')),
              ],
              selected: {_recentFilter},
              onSelectionChanged: (s) => setState(() => _recentFilter = s.first),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Text(emptyText),
          )
        else
          ...filtered.take(_recentShown).map((log) => Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: Icon(reasonIcon(log.reason), color: reasonColor(context, log.reason)),
              title: Text(
                reasonLabel(log.reason),
                style: TextStyle(
                  color: reasonColor(context, log.reason),
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                '${timeFormat.format(log.timestamp.toLocal())} · '
                '${log.voltage.toStringAsFixed(1)} V',
              ),
              trailing: Text('${log.current.toStringAsFixed(2)} A'),
            ),
          )),
      ],
    );
  }

  Future<void> _confirmOff(BuildContext context, ChannelReading reading) async {
    if (!reading.canTurnOff) return;
    final service = context.read<SupabaseService>();
    final messenger = ScaffoldMessenger.of(context);

    final confirmed = await showOffConfirmationDialog(
      context,
      channel: reading.channelNumber,
    );
    
    if (!confirmed || !mounted) return;

    final deviceId = reading.deviceId;
    final channelNumber = reading.channelNumber;
    
    await service.sendOffCommand(
      deviceId: deviceId,
      channel: channelNumber,
    );

    if (mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Off command sent!')),
      );
    }
  }
}

enum _RecentFilter { all, on, off }
