import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/off_log.dart';
import '../theme/app_theme.dart';

enum _EventFilter { all, on, off }

/// On/off history for every computer, following each channel's status: a
/// database trigger logs 'Turned On' / 'Turned Off' whenever a channel's
/// breaker status changes, and off events the firmware caused itself keep
/// their specific reason (Manual Off, Scheduled Off, Overcurrent) instead.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  int? _channelFilter;
  _EventFilter _eventFilter = _EventFilter.all;

  @override
  Widget build(BuildContext context) {
    final logs = context.watch<List<OffLog>>();
    final filtered = logs.where((log) {
      if (_channelFilter != null && log.channel != _channelFilter) return false;
      return switch (_eventFilter) {
        _EventFilter.all => true,
        _EventFilter.on => log.isOnEvent,
        _EventFilter.off => !log.isOnEvent,
      };
    }).toList();
    final dateFormat = DateFormat('MMM d, y · h:mm a');

    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Computer:'),
                    const SizedBox(width: 8),
                    DropdownButton<int?>(
                      value: _channelFilter,
                      items: [
                        const DropdownMenuItem(value: null, child: Text('All')),
                        for (final c in [1, 2, 3, 4])
                          DropdownMenuItem(value: c, child: Text('$c')),
                      ],
                      onChanged: (value) => setState(() => _channelFilter = value),
                    ),
                  ],
                ),
                SegmentedButton<_EventFilter>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: _EventFilter.all, label: Text('All')),
                    ButtonSegment(value: _EventFilter.on, label: Text('ON')),
                    ButtonSegment(value: _EventFilter.off, label: Text('OFF')),
                  ],
                  selected: {_eventFilter},
                  onSelectionChanged: (s) => setState(() => _eventFilter = s.first),
                ),
              ],
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      'No events yet.',
                      style: TextStyle(color: Colors.grey[600]),
                    ),
                  )
                : ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final log = filtered[index];
                      final color = reasonColor(context, log.reason);
                      return Card(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: color.withValues(alpha: 0.15),
                            child: Icon(reasonIcon(log.reason), color: color),
                          ),
                          title: Text(
                            'Computer ${log.channel} · ${reasonLabel(log.reason)}',
                          ),
                          subtitle: Text(
                            '${dateFormat.format(log.timestamp.toLocal())}'
                            '${log.triggeredBy != null ? ' · ${log.triggeredBy}' : ''}\n'
                            '${log.voltage.toStringAsFixed(1)} V · '
                            '${log.current.toStringAsFixed(2)} A · '
                            '${log.power.toStringAsFixed(1)} W',
                          ),
                          isThreeLine: true,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

String reasonLabel(String reason) => switch (reason) {
      'Turned On' => 'ON',
      'Turned Off' => 'OFF',
      _ => reason,
    };

IconData reasonIcon(String reason) {
  switch (reason) {
    case 'Turned On':
      return Icons.power;
    case 'Scheduled Off':
      return Icons.schedule;
    default:
      return Icons.power_off;
  }
}

Color reasonColor(BuildContext context, String reason) {
  switch (reason) {
    case 'Turned On':
      return AppColors.success;
    case 'Overcurrent':
      return AppColors.danger;
    case 'Turned Off':
      return Colors.blueGrey;
    case 'Manual Off':
      return AppColors.warning;
    case 'Scheduled Off':
      return AppColors.primary;
    default:
      return Theme.of(context).colorScheme.primary;
  }
}
