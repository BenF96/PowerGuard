import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:provider/provider.dart';

import '../models/device.dart';
import '../services/desktop_overcurrent_alarm.dart';
import '../services/desktop_window.dart';
import '../services/realtime_alert_service.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import 'dashboard_page.dart';
import 'history_page.dart';
import 'schedules_page.dart';
import 'settings_page.dart';

/// Window widths at which the bottom bar becomes a side rail, and the rail
/// shows its labels next to the icons.
const double kRailBreakpoint = 840;
const double kExtendedRailBreakpoint = 1200;

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;
  StreamSubscription<AppAlert>? _alertSubscription;
  StreamSubscription<OvercurrentEvent>? _desktopAlarmSubscription;
  DesktopOvercurrentAlarm? _desktopAlarm;
  bool _overcurrentDialogShowing = false;

  static const _pages = [
    DashboardPage(),
    SchedulesPage(),
    HistoryPage(),
    SettingsPage(),
  ];

  static const _destinations = [
    (icon: Icons.dashboard_outlined, selected: Icons.dashboard, label: 'Dashboard'),
    (icon: Icons.schedule_outlined, selected: Icons.schedule, label: 'Schedules'),
    (icon: Icons.history_outlined, selected: Icons.history, label: 'History'),
    (icon: Icons.settings_outlined, selected: Icons.settings, label: 'Settings'),
  ];

  @override
  void initState() {
    super.initState();
    if (DesktopWindow.isAndroid) {
      // The overcurrent watch itself runs in the foreground-service isolate
      // (OvercurrentTaskHandler) so it keeps working while the app is
      // backgrounded; this just surfaces it as an in-app dialog when the
      // app happens to be open.
      FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    } else if (DesktopWindow.isDesktop) {
      // No background service on desktop: watch from the app itself while
      // it's signed in (this widget only exists while signed in).
      final service = context.read<SupabaseService>();
      final alarm = DesktopOvercurrentAlarm(
        service.channelsStream(),
        service.devicesStream(),
      );
      _desktopAlarm = alarm;
      _desktopAlarmSubscription = alarm.events.listen(
        (e) => _showOvercurrentDialog(e.channel, e.current, e.limitA, alarm.acknowledge),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _alertSubscription ??= context
        .read<RealtimeAlertService>()
        .alerts
        .listen(_showAlert);
  }

  void _onTaskData(Object data) {
    if (data is! Map || data['event'] != 'overcurrent') return;
    _showOvercurrentDialog(
      data['channel'] as int,
      (data['current'] as num).toDouble(),
      (data['limit'] as num?)?.toDouble() ?? kDefaultCurrentLimitA,
      () => FlutterForegroundTask.sendDataToTask({'ack': true}),
    );
  }

  void _showOvercurrentDialog(
    int channel,
    double current,
    double limitA,
    VoidCallback onAcknowledged,
  ) {
    if (!mounted || _overcurrentDialogShowing) return;
    _overcurrentDialogShowing = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: AppColors.danger,
          size: 40,
        ),
        title: const Text('Overcurrent Detected'),
        content: Text(
          'Computer $channel is drawing ${current.toStringAsFixed(1)} A, '
          'above the ${formatAmps(limitA)} A safety limit.',
        ),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Acknowledge'),
          ),
        ],
      ),
    ).then((_) {
      _overcurrentDialogShowing = false;
      onAcknowledged();
    });
  }

  void _showAlert(AppAlert alert) {
    if (!mounted) return;
    final color = switch (alert.level) {
      AppAlertLevel.danger => AppColors.danger,
      AppAlertLevel.warning => AppColors.warning,
      AppAlertLevel.info => Theme.of(context).colorScheme.primary,
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: color,
        content: Text(alert.message),
        // A narrower floating bar reads better than one spanning a wide
        // desktop window.
        behavior: SnackBarBehavior.floating,
        width: MediaQuery.sizeOf(context).width >= kRailBreakpoint ? 480 : null,
      ),
    );
  }

  @override
  void dispose() {
    _alertSubscription?.cancel();
    _desktopAlarmSubscription?.cancel();
    _desktopAlarm?.dispose();
    if (DesktopWindow.isAndroid) {
      FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    }
    super.dispose();
  }

  void _select(int value) => setState(() => _index = value);

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final body = IndexedStack(index: _index, children: _pages);

    if (width < kRailBreakpoint) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _select,
          destinations: [
            for (final d in _destinations)
              NavigationDestination(
                icon: Icon(d.icon),
                selectedIcon: Icon(d.selected),
                label: d.label,
              ),
          ],
        ),
      );
    }

    final extended = width >= kExtendedRailBreakpoint;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: _select,
            extended: extended,
            labelType: extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: extended
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bolt, color: scheme.primary, size: 28),
                        const SizedBox(width: 8),
                        Text(
                          'PowerGuard',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ],
                    )
                  : Icon(Icons.bolt, color: scheme.primary, size: 28),
            ),
            destinations: [
              for (final d in _destinations)
                NavigationRailDestination(
                  icon: Icon(d.icon),
                  selectedIcon: Icon(d.selected),
                  label: Text(d.label),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}
