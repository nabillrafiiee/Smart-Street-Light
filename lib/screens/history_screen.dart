import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../format.dart';
import '../models.dart';
import '../repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.repo});

  final TelemetryRepository repo;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  // Raw readings are kept for 3 days (see the migration's pg_cron job).
  static const _ranges = [1, 6, 24, 72];

  int _hours = 6;
  late Future<_Series> _future = _load();
  DateTime _loadedAt = DateTime.now();

  Future<_Series> _load() async {
    _loadedAt = DateTime.now();
    final points = await widget.repo.history(_hours);
    return _Series(points, _hours, _loadedAt);
  }

  Future<void> _reload() async {
    final f = _load();
    setState(() => _future = f);
    await f.catchError((_) => _Series(const [], _hours, _loadedAt));
  }

  void _setRange(int hours) {
    _hours = hours;
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _reload,
      color: Palette.sodium,
      backgroundColor: Palette.surfaceRaised,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('History', style: Txt.title(size: 24))),
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [
                        for (final h in _ranges)
                          ButtonSegment(value: h, label: Text(h < 24 ? '${h}h' : '${h ~/ 24}d')),
                      ],
                      selected: {_hours},
                      onSelectionChanged: (s) => _setRange(s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FutureBuilder<_Series>(
                  future: _future,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const SizedBox(
                        height: 320,
                        child: Center(
                          child: SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Palette.textMuted),
                          ),
                        ),
                      );
                    }
                    if (snap.hasError) {
                      return MessageView(
                        title: 'Could not load history',
                        body: '${snap.error}',
                        action: OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                      );
                    }
                    final series = snap.data!;
                    if (series.points.isEmpty) {
                      return MessageView(
                        icon: Icons.show_chart,
                        title: 'Nothing recorded yet',
                        body: 'No readings in the last ${series.rangeLabel}. Charts fill in as the pole uploads.',
                      );
                    }
                    return _Charts(series: series);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// History points placed on an x axis of minutes since the start of the range.
class _Series {
  _Series(this.points, this.hours, DateTime loadedAt) : start = loadedAt.subtract(Duration(hours: hours));

  final List<HistoryPoint> points;
  final int hours;
  final DateTime start;

  double get maxX => hours * 60.0;
  double get bucketMinutes => maxX / 120;
  String get rangeLabel => hours < 24 ? '$hours ${hours == 1 ? 'hour' : 'hours'}' : '${hours ~/ 24} days';

  double x(HistoryPoint p) => p.time.difference(start).inSeconds / 60.0;
  DateTime timeAt(double x) => start.add(Duration(seconds: (x * 60).round()));

  /// Spots with a break wherever the pole was offline.
  List<FlSpot> spots(double Function(HistoryPoint) y) {
    final out = <FlSpot>[];
    double? prevX;
    for (final p in points) {
      final px = x(p);
      if (prevX != null && px - prevX > bucketMinutes * 2.5) out.add(FlSpot.nullSpot);
      out.add(FlSpot(px, y(p)));
      prevX = px;
    }
    return out;
  }

  /// Shaded stretches where it was dark for most of the bucket.
  List<VerticalRangeAnnotation> nightBands() {
    final bands = <VerticalRangeAnnotation>[];
    double? from;
    double to = 0;
    for (final p in points) {
      final px = x(p);
      final night = p.nightShare >= 0.5;
      if (night && from != null && px - to <= bucketMinutes * 1.5) {
        to = px + bucketMinutes;
      } else if (night) {
        if (from != null) bands.add(_band(from, to));
        from = px;
        to = px + bucketMinutes;
      } else if (from != null) {
        bands.add(_band(from, to));
        from = null;
      }
    }
    if (from != null) bands.add(_band(from, to));
    return bands;
  }

  VerticalRangeAnnotation _band(double a, double b) =>
      VerticalRangeAnnotation(x1: a, x2: math.min(b, maxX), color: const Color(0xFF1B2230));

  String axisLabel(double x) {
    final t = timeAt(x);
    return hours <= 24 ? Fmt.hm(t) : DateFormat('EEE HH:mm').format(t);
  }
}

class _Charts extends StatelessWidget {
  const _Charts({required this.series});

  final _Series series;

  @override
  Widget build(BuildContext context) {
    final pts = series.points;
    final vehicles = pts.fold<int>(0, (s, p) => s + p.vehicles);
    final avgOutput = pts.map((p) => p.brightness).reduce((a, b) => a + b) / pts.length;
    final nightShare = pts.map((p) => p.nightShare).reduce((a, b) => a + b) / pts.length;
    final rainShare = pts.map((p) => p.rainShare).reduce((a, b) => a + b) / pts.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Row(
            children: [
              Expanded(child: _Summary('Vehicles', Readout(Fmt.count(vehicles), '', size: 22))),
              Expanded(child: _Summary('Avg output', Readout(avgOutput.toStringAsFixed(0), '%', size: 22))),
              Expanded(child: _Summary('Dark', Readout((nightShare * 100).toStringAsFixed(0), '%', size: 22))),
              Expanded(child: _Summary('Rain', Readout((rainShare * 100).toStringAsFixed(0), '%', size: 22))),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ChartPanel(
          title: 'Smart lamp output',
          legend: const [_Key('Output', Palette.sodium), _Key('Dark', Color(0xFF2A3446), block: true)],
          child: _OutputChart(series: series),
        ),
        const SizedBox(height: 10),
        _ChartPanel(
          title: 'Power draw',
          legend: const [_Key('Smart lamps', Palette.sodium), _Key('Conventional × 3', Palette.reference)],
          child: _PowerChart(series: series),
        ),
        const SizedBox(height: 10),
        _ChartPanel(
          title: 'Vehicles',
          child: _VehicleChart(series: series),
        ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary(this.label, this.value);

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(label, style: Txt.label()), const SizedBox(height: 6), value],
      );
}

class _Key {
  const _Key(this.label, this.color, {this.block = false});

  final String label;
  final Color color;
  final bool block;
}

class _ChartPanel extends StatelessWidget {
  const _ChartPanel({required this.title, required this.child, this.legend = const []});

  final String title;
  final List<_Key> legend;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Txt.title(size: 15)),
          if (legend.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                for (final k in legend)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: k.block ? 10 : 12,
                        height: k.block ? 10 : 2.5,
                        decoration: BoxDecoration(color: k.color, borderRadius: BorderRadius.circular(2)),
                      ),
                      const SizedBox(width: 6),
                      Text(k.label, style: Txt.label(color: Palette.textMuted).copyWith(fontSize: 11.5)),
                    ],
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(height: 170, child: child),
        ],
      ),
    );
  }
}

// ---------- shared chart styling ----------

TextStyle get _axisStyle => Txt.readout(10.5, color: Palette.textFaint, weight: FontWeight.w400);

FlTitlesData _titles(_Series s, {required double yInterval, required String Function(double) yLabel}) {
  const none = AxisTitles(sideTitles: SideTitles(showTitles: false));
  return FlTitlesData(
    topTitles: none,
    rightTitles: none,
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 46,
        interval: yInterval,
        getTitlesWidget: (v, meta) => SideTitleWidget(meta: meta, child: Text(yLabel(v), style: _axisStyle)),
      ),
    ),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 24,
        interval: s.maxX / 4,
        getTitlesWidget: (v, meta) {
          // Skip the label at the very end; it would be clipped.
          if (v >= s.maxX - 1) return const SizedBox.shrink();
          return SideTitleWidget(meta: meta, child: Text(s.axisLabel(v), style: _axisStyle));
        },
      ),
    ),
  );
}

FlGridData _grid(double interval) => FlGridData(
      drawVerticalLine: false,
      horizontalInterval: interval,
      getDrawingHorizontalLine: (_) => const FlLine(color: Palette.line, strokeWidth: 1),
    );

LineTouchData _touch(_Series s, String Function(LineBarSpot) text) => LineTouchData(
      touchTooltipData: LineTouchTooltipData(
        getTooltipColor: (_) => Palette.surfaceRaised,
        fitInsideHorizontally: true,
        fitInsideVertically: true,
        getTooltipItems: (spots) => [
          for (final (i, spot) in spots.indexed)
            LineTooltipItem(
              i == 0 ? '${Fmt.hm(s.timeAt(spot.x))}\n${text(spot)}' : text(spot),
              Txt.readout(11.5, color: spot.bar.color ?? Palette.text, weight: FontWeight.w400),
            ),
        ],
      ),
    );

class _OutputChart extends StatelessWidget {
  const _OutputChart({required this.series});

  final _Series series;

  @override
  Widget build(BuildContext context) {
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: series.maxX,
        minY: 0,
        maxY: 100,
        clipData: const FlClipData.all(),
        rangeAnnotations: RangeAnnotations(verticalRangeAnnotations: series.nightBands()),
        gridData: _grid(50),
        borderData: FlBorderData(show: false),
        titlesData: _titles(series, yInterval: 50, yLabel: (v) => '${v.toInt()}%'),
        lineTouchData: _touch(series, (s) => '${s.y.toStringAsFixed(0)}%'),
        lineBarsData: [
          LineChartBarData(
            spots: series.spots((p) => p.brightness),
            color: Palette.sodium,
            barWidth: 2,
            isStepLineChart: true,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
    );
  }
}

class _PowerChart extends StatelessWidget {
  const _PowerChart({required this.series});

  final _Series series;

  @override
  Widget build(BuildContext context) {
    final peak = series.points
        .map((p) => math.max(p.smartPowerMw, p.referencePowerMw * 3))
        .fold<double>(0, math.max);
    final interval = _niceStep(peak / 2);
    final maxY = math.max(interval * 2, interval * (peak / interval).ceil());

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: series.maxX,
        minY: 0,
        maxY: maxY,
        clipData: const FlClipData.all(),
        gridData: _grid(interval),
        borderData: FlBorderData(show: false),
        titlesData: _titles(series, yInterval: interval, yLabel: (v) {
          if (v >= 1000) return '${(v / 1000).toStringAsFixed(v % 1000 == 0 ? 0 : 1)} W';
          return '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)} mW';
        }),
        lineTouchData: _touch(series, (s) {
          final p = Fmt.power(s.y);
          return '${p.value} ${p.unit}';
        }),
        lineBarsData: [
          LineChartBarData(
            spots: series.spots((p) => p.referencePowerMw * 3),
            color: Palette.reference,
            barWidth: 1.5,
            dashArray: const [4, 4],
            dotData: const FlDotData(show: false),
          ),
          LineChartBarData(
            spots: series.spots((p) => p.smartPowerMw),
            color: Palette.sodium,
            barWidth: 2,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
    );
  }
}

class _VehicleChart extends StatelessWidget {
  const _VehicleChart({required this.series});

  final _Series series;
  static const _slots = 24;

  @override
  Widget build(BuildContext context) {
    final slotMinutes = series.maxX / _slots;
    final counts = List<int>.filled(_slots, 0);
    for (final p in series.points) {
      final i = (series.x(p) / slotMinutes).floor().clamp(0, _slots - 1);
      counts[i] += p.vehicles;
    }
    final peak = counts.fold<int>(0, math.max);
    final interval = _niceStep(math.max(peak, 2) / 2).ceilToDouble();

    return LayoutBuilder(builder: (context, c) {
      final barWidth = math.max(3.0, (c.maxWidth - 40) / _slots * 0.6);
      return BarChart(
        BarChartData(
          minY: 0,
          maxY: math.max(interval * 2, interval * (peak / interval).ceil()),
          gridData: _grid(interval),
          borderData: FlBorderData(show: false),
          alignment: BarChartAlignment.spaceBetween,
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 46,
                interval: interval,
                getTitlesWidget: (v, meta) =>
                    SideTitleWidget(meta: meta, child: Text(v.toInt().toString(), style: _axisStyle)),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (i % 6 != 0) return const SizedBox.shrink();
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(series.axisLabel(i * slotMinutes), style: _axisStyle),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => Palette.surfaceRaised,
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                '${series.axisLabel(group.x * slotMinutes)}\n${rod.toY.toInt()} vehicles',
                Txt.readout(11.5, weight: FontWeight.w400),
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < _slots; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: counts[i].toDouble(),
                    width: barWidth,
                    color: Palette.text.withValues(alpha: 0.75),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                  ),
                ],
              ),
          ],
        ),
      );
    });
  }
}

/// Rounds up to 1, 2 or 5 times a power of ten, for readable axis steps.
double _niceStep(double raw) {
  if (raw <= 0) return 1;
  final exp = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final f = raw / exp;
  final nice = f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10;
  return nice * exp;
}
