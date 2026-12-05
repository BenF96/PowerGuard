import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/daily_energy.dart';
import '../theme/app_theme.dart';
import '../theme/design_tokens.dart';

/// One bar / row in the consumption history: a day, a week or a month.
class ConsumptionPeriod {
  const ConsumptionPeriod({
    required this.label,
    required this.shortLabel,
    required this.kwh,
    this.isCurrent = false,
    this.day,
  });

  /// Full label for the detail panel and breakdown list ("Yesterday",
  /// "Nov 16 – Nov 22", "October 2026").
  final String label;

  /// Compact label under the chart's bars ("Mon", "Nov 16", "Oct").
  final String shortLabel;

  /// Null when nothing was recorded in this period.
  final double? kwh;

  /// Today / this week / this month: still in progress, so it keeps growing
  /// and is left out of the average and the period-over-period change.
  final bool isCurrent;

  /// The local calendar day, for Daily periods only: lets the card load
  /// that day's hourly breakdown.
  final DateTime? day;
}

enum ConsumptionView { daily, weekly, monthly }

extension on ConsumptionView {
  String get title => switch (this) {
        ConsumptionView.daily => 'Daily',
        ConsumptionView.weekly => 'Weekly',
        ConsumptionView.monthly => 'Monthly',
      };

  String get unitNoun => switch (this) {
        ConsumptionView.daily => 'day',
        ConsumptionView.weekly => 'week',
        ConsumptionView.monthly => 'month',
      };

  String get currentNoun => switch (this) {
        ConsumptionView.daily => 'Today',
        ConsumptionView.weekly => 'This week',
        ConsumptionView.monthly => 'This month',
      };
}

/// Consumption history for one channel, switched by a Daily / Weekly /
/// Monthly toggle. Shows summary stats, a tappable bar chart with an average
/// line, a detail panel for the selected period and a full breakdown list.
///
/// Each list passed in is newest first.
class ConsumptionHistoryCard extends StatefulWidget {
  const ConsumptionHistoryCard({
    super.key,
    required this.daily,
    required this.weekly,
    required this.monthly,
    this.dailyLoading = false,
    this.dailyFailed = false,
    this.loadHourly,
  });

  final List<ConsumptionPeriod> daily;
  final List<ConsumptionPeriod> weekly;
  final List<ConsumptionPeriod> monthly;

  /// Daily and weekly come from the same RPC, so these cover both views.
  final bool dailyLoading;
  final bool dailyFailed;

  /// Loads one day's per-hour consumption (hours 0-23) for the Daily view's
  /// hourly breakdown. Without it the breakdown isn't shown.
  final Future<List<HourlyEnergy>> Function(DateTime day)? loadHourly;

  @override
  State<ConsumptionHistoryCard> createState() => _ConsumptionHistoryCardState();
}

class _ConsumptionHistoryCardState extends State<ConsumptionHistoryCard> {
  ConsumptionView _view = ConsumptionView.daily;

  /// Index into the newest-first period list; null = the newest one.
  int? _selected;

  /// Hourly breakdowns already loaded for past (complete) days, which can't
  /// change, so re-selecting one doesn't refetch it. Today is never cached.
  final Map<DateTime, List<HourlyEnergy>> _hourlyCache = {};

  List<ConsumptionPeriod> get _periods => switch (_view) {
        ConsumptionView.daily => widget.daily,
        ConsumptionView.weekly => widget.weekly,
        ConsumptionView.monthly => widget.monthly,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final periods = _periods;
    final usesRpc = _view != ConsumptionView.monthly;
    final hasData = periods.any((p) => p.kwh != null);

    Widget body;
    if (usesRpc && widget.dailyLoading) {
      body = const _Placeholder(child: CircularProgressIndicator());
    } else if (usesRpc && widget.dailyFailed && periods.isEmpty) {
      body = const _Placeholder(
        icon: Icons.cloud_off,
        message: 'Could not load consumption history.',
      );
    } else if (!hasData) {
      body = const _Placeholder(
        icon: Icons.bolt_outlined,
        message: 'No readings recorded in this period yet.',
      );
    } else {
      final selected = (_selected ?? 0).clamp(0, periods.length - 1);
      final stats = _Stats.of(periods);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StatsRow(stats: stats, view: _view),
          const SizedBox(height: DesignTokens.spacingMedium),
          _BarChart(
            periods: periods,
            average: stats.average,
            selected: selected,
            onSelect: (i) => setState(() => _selected = i),
          ),
          const SizedBox(height: DesignTokens.spacingMedium),
          _DetailPanel(
            period: periods[selected],
            previous: _previousWithData(periods, selected),
            stats: stats,
            view: _view,
          ),
          if (_view == ConsumptionView.daily &&
              widget.loadHourly != null &&
              periods[selected].day != null &&
              periods[selected].kwh != null) ...[
            const SizedBox(height: DesignTokens.spacingMedium),
            _HourlyBreakdown(
              key: ValueKey(periods[selected].day),
              day: periods[selected].day!,
              isToday: periods[selected].isCurrent,
              dayKwh: periods[selected].kwh,
              load: widget.loadHourly!,
              cache: _hourlyCache,
            ),
          ],
          const SizedBox(height: DesignTokens.spacingMedium),
          Text(
            _view == ConsumptionView.daily ? 'Daily breakdown' : 'Breakdown',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: DesignTokens.spacingXSmall),
          for (var i = 0; i < periods.length; i++)
            _BreakdownRow(
              period: periods[i],
              previous: _previousWithData(periods, i),
              total: stats.total,
              selected: i == selected,
              onTap: () => setState(() => _selected = i),
            ),
        ],
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacingMedium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.insights, color: theme.colorScheme.primary),
                const SizedBox(width: DesignTokens.spacingSmall),
                Expanded(
                  child: Text('Consumption History', style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: DesignTokens.spacingMedium),
            SegmentedButton<ConsumptionView>(
              showSelectedIcon: false,
              segments: [
                for (final v in ConsumptionView.values)
                  ButtonSegment(value: v, label: Text(v.title)),
              ],
              selected: {_view},
              onSelectionChanged: (s) => setState(() {
                _view = s.first;
                _selected = null;
              }),
            ),
            const SizedBox(height: DesignTokens.spacingMedium),
            AnimatedSwitcher(
              duration: DesignTokens.animStandard,
              child: KeyedSubtree(key: ValueKey(_view), child: body),
            ),
            const SizedBox(height: DesignTokens.spacingSmall),
            Text(
              _footnote(_view),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _footnote(ConsumptionView view) => switch (view) {
        ConsumptionView.daily =>
          'Days follow this phone\'s time zone. Today is in progress and '
              'updates every minute. Tap a day to see its hourly breakdown.',
        ConsumptionView.weekly =>
          'Weeks run Monday to Sunday, summed from daily totals. This week is '
              'in progress.',
        ConsumptionView.monthly =>
          'This month is live. Past months are archived on the 1st and kept '
              'permanently.',
      };

  /// The next older period with data, for "vs previous" comparisons.
  static ConsumptionPeriod? _previousWithData(List<ConsumptionPeriod> periods, int index) {
    for (var i = index + 1; i < periods.length; i++) {
      if (periods[i].kwh != null) return periods[i];
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Stats
// ---------------------------------------------------------------------------

class _Stats {
  const _Stats({
    required this.total,
    required this.average,
    required this.peak,
    required this.changePct,
    required this.changeFrom,
    required this.changeTo,
  });

  final double total;

  /// Mean of complete periods with data (the in-progress one would drag it
  /// down); falls back to every period with data when none are complete.
  final double? average;
  final ConsumptionPeriod? peak;

  /// Latest complete period vs the one before it.
  final double? changePct;
  final ConsumptionPeriod? changeFrom;
  final ConsumptionPeriod? changeTo;

  static _Stats of(List<ConsumptionPeriod> periods) {
    final withData = periods.where((p) => p.kwh != null).toList();
    final complete = withData.where((p) => !p.isCurrent).toList();
    final total = withData.fold<double>(0, (t, p) => t + p.kwh!);
    final basis = complete.isNotEmpty ? complete : withData;
    final average = basis.isEmpty
        ? null
        : basis.fold<double>(0, (t, p) => t + p.kwh!) / basis.length;
    final peak = withData.isEmpty
        ? null
        : withData.reduce((a, b) => b.kwh! > a.kwh! ? b : a);

    double? changePct;
    ConsumptionPeriod? from;
    ConsumptionPeriod? to;
    if (complete.length >= 2) {
      to = complete[0];
      from = complete[1];
      if (from.kwh! > 0) changePct = (to.kwh! - from.kwh!) / from.kwh! * 100;
    }
    return _Stats(
      total: total,
      average: average,
      peak: peak,
      changePct: changePct,
      changeFrom: from,
      changeTo: to,
    );
  }
}

String _kwh(double value) {
  if (value >= 100) return value.toStringAsFixed(1);
  if (value >= 10) return value.toStringAsFixed(2);
  return value.toStringAsFixed(3);
}

String _pct(double value) =>
    '${value >= 0 ? '+' : '−'}${value.abs().toStringAsFixed(value.abs() >= 10 ? 0 : 1)}%';

// More energy than before is the "bad" direction for a power monitor.
Color _changeColor(BuildContext context, double pct) {
  if (pct.abs() < 0.5) return Theme.of(context).colorScheme.onSurfaceVariant;
  return pct > 0 ? AppColors.danger : AppColors.success;
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.stats, required this.view});

  final _Stats stats;
  final ConsumptionView view;

  @override
  Widget build(BuildContext context) {
    final change = stats.changePct;
    final tiles = [
      _StatTile(
        icon: Icons.functions,
        label: 'Total',
        value: '${_kwh(stats.total)} kWh',
      ),
      _StatTile(
        icon: Icons.show_chart,
        label: 'Avg / ${view.unitNoun}',
        value: stats.average == null ? '—' : '${_kwh(stats.average!)} kWh',
      ),
      _StatTile(
        icon: Icons.arrow_upward,
        label: 'Peak',
        value: stats.peak == null ? '—' : '${_kwh(stats.peak!.kwh!)} kWh',
        caption: stats.peak?.label,
      ),
      _StatTile(
        icon: change == null
            ? Icons.compare_arrows
            : (change >= 0 ? Icons.trending_up : Icons.trending_down),
        label: 'Change',
        value: change == null ? '—' : _pct(change),
        valueColor: change == null ? null : _changeColor(context, change),
        caption: stats.changeTo == null
            ? 'Needs 2 full ${view.unitNoun}s'
            : '${stats.changeTo!.label} vs before',
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // Four across on wide screens, 2x2 on phones.
        final perRow = constraints.maxWidth >= 520 ? 4 : 2;
        const gap = DesignTokens.spacingSmall;
        final width = (constraints.maxWidth - gap * (perRow - 1)) / perRow;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final t in tiles) SizedBox(width: width, child: t)],
        );
      },
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    this.caption,
    this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? caption;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(DesignTokens.spacingSmall + 4),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(DesignTokens.radiusSmall),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: scheme.primary),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
            ),
          ),
          Text(
            caption ?? ' ',
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bar chart
// ---------------------------------------------------------------------------

class _BarChart extends StatelessWidget {
  const _BarChart({
    required this.periods,
    required this.average,
    required this.selected,
    required this.onSelect,
    this.labelEvery = 1,
  });

  /// Newest first; drawn oldest-to-newest left to right.
  final List<ConsumptionPeriod> periods;
  final double? average;
  final int selected;
  final ValueChanged<int> onSelect;

  /// Label only every n-th bar (oldest first), for charts with many bars
  /// such as the 24 hours of a day. The selected bar is always labelled.
  final int labelEvery;

  static const _axisWidth = 44.0;
  static const _chartHeight = 170.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ordered = periods.reversed.toList();
    final selectedOrdered = periods.length - 1 - selected;
    final maxKwh = periods.fold<double>(0, (m, p) => math.max(m, p.kwh ?? 0));
    final axisMax = _niceCeil(math.max(maxKwh, average ?? 0));
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontSize: 10,
    );

    return Column(
      children: [
        SizedBox(
          height: _chartHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _axisWidth,
                child: Stack(
                  children: [
                    for (final f in const [0.0, 0.5, 1.0])
                      Positioned(
                        right: 6,
                        top: (1 - f) * (_chartHeight - 12),
                        child: Text(_kwh(axisMax * f), style: labelStyle),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final slot = constraints.maxWidth / ordered.length;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) {
                        final i = (d.localPosition.dx / slot)
                            .floor()
                            .clamp(0, ordered.length - 1);
                        onSelect(periods.length - 1 - i);
                      },
                      child: TweenAnimationBuilder<double>(
                        // Re-run the grow-in when the data set changes.
                        key: ValueKey(ordered.map((p) => p.label).join('|')),
                        tween: Tween(begin: 0, end: 1),
                        duration: DesignTokens.animSlow,
                        curve: Curves.easeOutCubic,
                        builder: (context, t, _) => CustomPaint(
                          size: Size.infinite,
                          painter: _BarPainter(
                            values: [for (final p in ordered) p.kwh],
                            current: [for (final p in ordered) p.isCurrent],
                            selected: selectedOrdered,
                            axisMax: axisMax,
                            average: average,
                            progress: t,
                            barColor: scheme.primary,
                            gridColor: scheme.outlineVariant,
                            averageColor: scheme.tertiary,
                            emptyColor: scheme.onSurfaceVariant.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(width: _axisWidth),
            for (var i = 0; i < ordered.length; i++)
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    i % labelEvery == 0 || i == selectedOrdered ? ordered[i].shortLabel : '',
                    style: labelStyle?.copyWith(
                      fontWeight: i == selectedOrdered ? FontWeight.w700 : null,
                      color: i == selectedOrdered ? scheme.primary : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: DesignTokens.spacingSmall),
        Wrap(
          spacing: DesignTokens.spacingMedium,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            _Legend(swatch: _Swatch.solid(scheme.primary), label: 'Complete'),
            _Legend(swatch: _Swatch.outlined(scheme.primary), label: 'In progress'),
            if (average != null)
              _Legend(swatch: _Swatch.dashed(scheme.tertiary), label: 'Average'),
          ],
        ),
      ],
    );
  }

  /// Rounds up to 1, 2 or 5 x 10^n so axis labels stay readable.
  static double _niceCeil(double value) {
    if (value <= 0) return 1;
    final magnitude = math.pow(10, (math.log(value) / math.ln10).floor()).toDouble();
    final n = value / magnitude;
    final nice = n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10;
    return nice * magnitude;
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.values,
    required this.current,
    required this.selected,
    required this.axisMax,
    required this.average,
    required this.progress,
    required this.barColor,
    required this.gridColor,
    required this.averageColor,
    required this.emptyColor,
  });

  final List<double?> values;
  final List<bool> current;
  final int selected;
  final double axisMax;
  final double? average;
  final double progress;
  final Color barColor;
  final Color gridColor;
  final Color averageColor;
  final Color emptyColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Small top inset so the 100% gridline isn't clipped.
    const top = 6.0;
    final plotHeight = size.height - top;
    double yFor(double v) => top + plotHeight * (1 - v / axisMax);

    final grid = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (final f in const [0.0, 0.5, 1.0]) {
      final y = yFor(axisMax * f);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final slot = size.width / values.length;
    final barWidth = math.min(slot * 0.62, 36.0);
    for (var i = 0; i < values.length; i++) {
      final cx = slot * i + slot / 2;
      final v = values[i];
      final isSelected = i == selected;

      if (isSelected) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(slot * i + 2, 0, slot - 4, size.height),
            const Radius.circular(6),
          ),
          Paint()..color = barColor.withValues(alpha: 0.07),
        );
      }

      if (v == null) {
        // No data: a small hollow marker on the baseline.
        canvas.drawCircle(
          Offset(cx, size.height - 3),
          2.5,
          Paint()..color = emptyColor,
        );
        continue;
      }

      final h = math.max(plotHeight * (v / axisMax) * progress, 2.0);
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barWidth / 2, size.height - h, barWidth, h),
        topLeft: const Radius.circular(5),
        topRight: const Radius.circular(5),
      );
      final alpha = isSelected ? 1.0 : 0.55;
      if (current[i]) {
        canvas.drawRRect(rect, Paint()..color = barColor.withValues(alpha: 0.18 * alpha + 0.05));
        canvas.drawRRect(
          rect,
          Paint()
            ..color = barColor.withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      } else {
        canvas.drawRRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                barColor.withValues(alpha: alpha),
                barColor.withValues(alpha: alpha * 0.7),
              ],
            ).createShader(rect.outerRect),
        );
      }
    }

    final avg = average;
    if (avg != null && avg > 0) {
      final y = yFor(avg);
      final dash = Paint()
        ..color = averageColor
        ..strokeWidth = 1.5;
      for (double x = 0; x < size.width; x += 8) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, size.width), y), dash);
      }
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.progress != progress ||
      old.selected != selected ||
      old.axisMax != axisMax ||
      old.average != average ||
      old.barColor != barColor ||
      old.values.length != values.length ||
      !_listEquals(old.values, values) ||
      !_listEquals(old.current, current);

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

enum _SwatchKind { solid, outlined, dashed }

class _Swatch {
  const _Swatch._(this.kind, this.color);
  factory _Swatch.solid(Color c) => _Swatch._(_SwatchKind.solid, c);
  factory _Swatch.outlined(Color c) => _Swatch._(_SwatchKind.outlined, c);
  factory _Swatch.dashed(Color c) => _Swatch._(_SwatchKind.dashed, c);

  final _SwatchKind kind;
  final Color color;
}

class _Legend extends StatelessWidget {
  const _Legend({required this.swatch, required this.label});

  final _Swatch swatch;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Widget mark = switch (swatch.kind) {
      _SwatchKind.solid => Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: swatch.color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      _SwatchKind.outlined => Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: swatch.color.withValues(alpha: 0.2),
            border: Border.all(color: swatch.color, width: 1.5),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      _SwatchKind.dashed => SizedBox(
          width: 16,
          height: 12,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(
              2,
              (_) => Container(width: 6, height: 2, color: swatch.color),
            ),
          ),
        ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Selected period detail
// ---------------------------------------------------------------------------

class _DetailPanel extends StatelessWidget {
  const _DetailPanel({
    required this.period,
    required this.previous,
    required this.stats,
    required this.view,
  });

  final ConsumptionPeriod period;
  final ConsumptionPeriod? previous;
  final _Stats stats;
  final ConsumptionView view;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kwh = period.kwh;

    final facts = <({String label, String value, Color? color})>[];
    if (kwh != null) {
      if (stats.total > 0) {
        facts.add((
          label: 'Share of total',
          value: '${(kwh / stats.total * 100).toStringAsFixed(1)}%',
          color: null,
        ));
      }
      final avg = stats.average;
      if (avg != null && avg > 0) {
        final pct = (kwh - avg) / avg * 100;
        facts.add((
          label: 'vs average',
          value: _pct(pct),
          color: period.isCurrent ? null : _changeColor(context, pct),
        ));
      }
      final prev = previous;
      if (prev != null && prev.kwh! > 0) {
        final pct = (kwh - prev.kwh!) / prev.kwh! * 100;
        facts.add((
          label: 'vs ${prev.label}',
          value: _pct(pct),
          color: period.isCurrent ? null : _changeColor(context, pct),
        ));
      }
      if (period.isCurrent && view == ConsumptionView.daily) {
        // Average power so far today: kWh over the hours elapsed.
        final now = DateTime.now();
        final hours = now.hour + now.minute / 60;
        if (hours >= 0.25) {
          facts.add((
            label: 'Avg power so far',
            value: '${(kwh / hours * 1000).toStringAsFixed(0)} W',
            color: null,
          ));
        }
      }
    }

    final status = kwh == null
        ? ('No data', scheme.onSurfaceVariant)
        : period.isCurrent
            ? ('In progress', scheme.tertiary)
            : ('Complete', scheme.primary);

    return AnimatedContainer(
      duration: DesignTokens.animFast,
      padding: const EdgeInsets.all(DesignTokens.spacingMedium),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(DesignTokens.radiusMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  period.label,
                  style: theme.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _Badge(label: status.$1, color: status.$2),
            ],
          ),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: kwh == null ? '—' : _kwh(kwh),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                  ),
                ),
                if (kwh != null)
                  TextSpan(
                    text: ' kWh',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (kwh == null)
            Text(
              'No readings were recorded this ${view.unitNoun} -- the device '
              'was offline, or it is older than the 3-month raw data window.',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: DesignTokens.spacingSmall),
            Wrap(
              spacing: DesignTokens.spacingLarge,
              runSpacing: DesignTokens.spacingSmall,
              children: [
                for (final f in facts)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        f.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        f.value,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: f.color,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          if (period.isCurrent && kwh != null) ...[
            const SizedBox(height: DesignTokens.spacingSmall),
            Text(
              '${view.currentNoun} is still in progress, so comparisons will '
              'change as it fills in.',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hourly breakdown of one day
// ---------------------------------------------------------------------------

String _hourName(int hour) {
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12 ${hour < 12 ? 'AM' : 'PM'}';
}

String _hourShort(int hour) {
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12${hour < 12 ? 'a' : 'p'}';
}

/// Per-hour consumption of the selected day: a 24-bar chart with an average
/// line, a summary of the selected hour and a list of the hours with data.
/// Today's breakdown reloads whenever the day's total changes (the page
/// refreshes it every minute); past days come from [cache] once loaded.
class _HourlyBreakdown extends StatefulWidget {
  const _HourlyBreakdown({
    super.key,
    required this.day,
    required this.isToday,
    required this.dayKwh,
    required this.load,
    required this.cache,
  });

  final DateTime day;
  final bool isToday;
  final double? dayKwh;
  final Future<List<HourlyEnergy>> Function(DateTime day) load;
  final Map<DateTime, List<HourlyEnergy>> cache;

  @override
  State<_HourlyBreakdown> createState() => _HourlyBreakdownState();
}

class _HourlyBreakdownState extends State<_HourlyBreakdown> {
  static const _collapsedRows = 6;

  List<HourlyEnergy>? _hours;
  bool _failed = false;
  int? _selectedHour;
  bool _showAll = false;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    final cached = widget.isToday ? null : widget.cache[widget.day];
    if (cached != null) {
      _hours = cached;
    } else {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant _HourlyBreakdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Today keeps growing: refresh quietly (keeping the current bars) when
    // the page's minute-by-minute refresh changes the day total.
    if (widget.isToday && widget.dayKwh != oldWidget.dayKwh) _load();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    try {
      final hours = await widget.load(widget.day);
      if (!mounted || seq != _loadSeq) return;
      if (!widget.isToday) widget.cache[widget.day] = hours;
      setState(() {
        _hours = hours;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hours = _hours;

    final header = Text(
      'Hourly breakdown',
      style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
    );

    Widget body;
    if (hours == null && _failed) {
      body = Row(
        children: [
          Icon(Icons.cloud_off, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: DesignTokens.spacingSmall),
          Expanded(
            child: Text(
              'Could not load the hourly breakdown.',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          TextButton(
            onPressed: () {
              setState(() => _failed = false);
              _load();
            },
            child: const Text('Retry'),
          ),
        ],
      );
    } else if (hours == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: DesignTokens.spacingLarge),
        child: Center(
          child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
        ),
      );
    } else if (!hours.any((h) => h.consumedKwh != null)) {
      body = Text(
        'No hourly readings were recorded on this day.',
        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      );
    } else {
      body = _buildBreakdown(context, hours);
    }

    return Container(
      padding: const EdgeInsets.all(DesignTokens.spacingMedium),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(DesignTokens.radiusMedium),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: DesignTokens.spacingSmall),
          AnimatedSwitcher(duration: DesignTokens.animFast, child: body),
        ],
      ),
    );
  }

  Widget _buildBreakdown(BuildContext context, List<HourlyEnergy> hours) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final currentHour = widget.isToday ? DateTime.now().hour : -1;

    final byHour = {for (final h in hours) h.hour: h.consumedKwh};
    // Chronological (0..23) for the list; the chart wants newest first.
    final chronological = [
      for (var h = 0; h < 24; h++)
        ConsumptionPeriod(
          label: '${_hourName(h)} – ${_hourName((h + 1) % 24)}',
          shortLabel: _hourShort(h),
          kwh: byHour[h],
          isCurrent: h == currentHour,
        ),
    ];
    final newestFirst = chronological.reversed.toList();
    final stats = _Stats.of(newestFirst);

    // Default selection: the hour in progress today, else the busiest hour.
    final peakHour = chronological.indexOf(stats.peak!);
    final selectedHour = _selectedHour ?? (currentHour >= 0 ? currentHour : peakHour);
    final selected = chronological[selectedHour];

    ConsumptionPeriod? previousWithData(int hour) {
      for (var h = hour - 1; h >= 0; h--) {
        if (chronological[h].kwh != null) return chronological[h];
      }
      return null;
    }

    final rows = [
      for (var h = 0; h < 24; h++)
        if (chronological[h].kwh != null) h,
    ];
    final visibleRows = _showAll || rows.length <= _collapsedRows + 1
        ? rows
        : _rowsAround(rows, selectedHour);

    final selectedKwh = selected.kwh;
    final summary = selectedKwh == null
        ? (selectedHour > currentHour && currentHour >= 0
            ? 'This hour hasn\'t happened yet.'
            : 'No readings were recorded in this hour.')
        : [
            '${_kwh(selectedKwh)} kWh',
            if (stats.total > 0) '${(selectedKwh / stats.total * 100).toStringAsFixed(1)}% of the day',
            // kWh over one hour is the average power in kW.
            if (!selected.isCurrent) 'avg ${(selectedKwh * 1000).toStringAsFixed(0)} W',
            if (selected.isCurrent) 'in progress',
          ].join(' · ');

    return Column(
      key: const ValueKey('hourly'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Peak ${_hourName(peakHour)} (${_kwh(stats.peak!.kwh!)} kWh) · '
          'avg ${stats.average == null ? '—' : _kwh(stats.average!)} kWh/hour',
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: DesignTokens.spacingSmall),
        _BarChart(
          periods: newestFirst,
          average: stats.average,
          selected: 23 - selectedHour,
          onSelect: (i) => setState(() => _selectedHour = 23 - i),
          labelEvery: 3,
        ),
        const SizedBox(height: DesignTokens.spacingSmall),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: DesignTokens.spacingSmall + 4,
            vertical: DesignTokens.spacingSmall,
          ),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(DesignTokens.radiusSmall),
          ),
          child: Row(
            children: [
              Icon(Icons.schedule, size: 16, color: scheme.primary),
              const SizedBox(width: DesignTokens.spacingSmall),
              Text(selected.label, style: theme.textTheme.titleSmall),
              const SizedBox(width: DesignTokens.spacingSmall),
              Expanded(
                child: Text(
                  summary,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: DesignTokens.spacingSmall),
        for (final h in visibleRows)
          _BreakdownRow(
            period: chronological[h],
            previous: previousWithData(h),
            total: stats.total,
            selected: h == selectedHour,
            onTap: () => setState(() => _selectedHour = h),
          ),
        if (visibleRows.length < rows.length || _showAll && rows.length > _collapsedRows + 1)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _showAll = !_showAll),
              icon: Icon(_showAll ? Icons.expand_less : Icons.expand_more),
              label: Text(_showAll ? 'Show fewer hours' : 'Show all ${rows.length} hours'),
            ),
          ),
      ],
    );
  }

  /// A window of [_collapsedRows] hours with data, around [selectedHour] so
  /// the selected bar's row is always visible.
  static List<int> _rowsAround(List<int> rows, int selectedHour) {
    var at = rows.indexOf(selectedHour);
    if (at < 0) at = rows.indexWhere((h) => h > selectedHour);
    if (at < 0) at = rows.length - 1;
    final start = (at - _collapsedRows ~/ 2).clamp(0, rows.length - _collapsedRows);
    return rows.sublist(start, start + _collapsedRows);
  }
}

// ---------------------------------------------------------------------------
// Breakdown list
// ---------------------------------------------------------------------------

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.period,
    required this.previous,
    required this.total,
    required this.selected,
    required this.onTap,
  });

  final ConsumptionPeriod period;
  final ConsumptionPeriod? previous;
  final double total;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kwh = period.kwh;
    final share = (kwh == null || total <= 0) ? 0.0 : kwh / total;

    double? change;
    final prev = previous;
    if (kwh != null && !period.isCurrent && prev != null && prev.kwh! > 0) {
      change = (kwh - prev.kwh!) / prev.kwh! * 100;
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DesignTokens.radiusSmall),
      child: AnimatedContainer(
        duration: DesignTokens.animFast,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? scheme.primary.withValues(alpha: 0.08) : null,
          borderRadius: BorderRadius.circular(DesignTokens.radiusSmall),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          period.label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: selected ? FontWeight.w600 : null,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (period.isCurrent) ...[
                        const SizedBox(width: 6),
                        _Badge(label: 'Live', color: scheme.tertiary),
                      ],
                    ],
                  ),
                ),
                if (change != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          change >= 0 ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                          size: 18,
                          color: _changeColor(context, change),
                        ),
                        Text(
                          _pct(change),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: _changeColor(context, change),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  kwh == null ? '—' : '${_kwh(kwh)} kWh',
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: share,
                      minHeight: 5,
                      color: scheme.primary.withValues(alpha: period.isCurrent ? 0.5 : 1),
                      backgroundColor: scheme.primary.withValues(alpha: 0.1),
                    ),
                  ),
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    kwh == null ? 'no data' : '${(share * 100).toStringAsFixed(1)}%',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({this.child, this.icon, this.message});

  final Widget? child;
  final IconData? icon;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DesignTokens.spacingLarge),
      child: Center(
        child: child ??
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 36, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(height: DesignTokens.spacingSmall),
                Text(
                  message ?? '',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
      ),
    );
  }
}
