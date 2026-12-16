import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config.dart';
import '../models.dart';
import '../repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// How fast each lamp is wearing out, from its daily full-power hours.
class MaintenanceScreen extends StatefulWidget {
  const MaintenanceScreen({super.key, required this.repo});

  final TelemetryRepository repo;

  @override
  State<MaintenanceScreen> createState() => _MaintenanceScreenState();
}

class _MaintenanceScreenState extends State<MaintenanceScreen> {
  late Future<List<LampDay>> _future = widget.repo.lampDays();

  Future<void> _reload() async {
    final f = widget.repo.lampDays();
    setState(() => _future = f);
    await f.catchError((_) => <LampDay>[]);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _reload,
      color: Palette.sodium,
      backgroundColor: Palette.surfaceRaised,
      child: FutureBuilder<List<LampDay>>(
        future: _future,
        builder: (context, snap) {
          final Widget body;
          if (snap.connectionState != ConnectionState.done) {
            body = const SizedBox(
              height: 320,
              child: Center(
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Palette.textMuted),
                ),
              ),
            );
          } else if (snap.hasError) {
            body = MessageView(
              title: 'Could not load lamp wear',
              body: '${snap.error}',
              action: OutlinedButton(onPressed: _reload, child: const Text('Try again')),
            );
          } else if (snap.data!.isEmpty) {
            body = const MessageView(
              icon: Icons.build_outlined,
              title: 'No full days recorded yet',
              body: 'Lamp wear is worked out each night at 00:10 from the day\'s readings. '
                  'Check back tomorrow.',
            );
          } else {
            body = _Report(days: snap.data!);
          }
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              ContentWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Maintenance', style: Txt.title(size: 24)),
                    const SizedBox(height: 16),
                    body,
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Report extends StatelessWidget {
  _Report({required List<LampDay> days})
      : simulated = days.any((d) => d.simulated),
        dayCount = days.map((d) => d.day).toSet().length,
        lamps = _byLamp(days);

  final bool simulated;
  final int dayCount;
  final List<LampWear> lamps;

  static List<LampWear> _byLamp(List<LampDay> days) {
    final groups = <int, List<LampDay>>{};
    for (final d in days) {
      groups.putIfAbsent(d.lampIndex, () => []).add(d);
    }
    final keys = groups.keys.toList()..sort();
    return [
      for (final k in keys)
        LampWear(lampIndex: k, lamp: groups[k]!.last.lamp, days: groups[k]!, ratedLifeHours: AppConfig.ratedLifeHours),
    ];
  }

  List<LampWear> get smart => lamps.where((l) => !l.isReference).toList();
  LampWear? get reference => lamps.where((l) => l.isReference).firstOrNull;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('From $dayCount days of lamp use', style: Txt.body(color: Palette.textMuted, size: 13.5)),
            if (simulated) ...[const SizedBox(width: 8), const SimulatedTag()],
          ],
        ),
        const SizedBox(height: 16),
        if (smart.isNotEmpty && reference != null) ...[
          _Comparison(smart: smart, reference: reference!),
          const SizedBox(height: 10),
          _WearChart(smart: smart, reference: reference!),
        ],
        const SectionHeader('Each lamp'),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (i, l) in lamps.indexed) ...[
                if (i > 0) const Divider(indent: 16, endIndent: 16),
                _LampWearRow(wear: l),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'How this is worked out: a lamp\'s wear is counted in full-power hours, so 10 hours at 30% '
            'counts as 3. A dimmed LED runs cooler and loses brightness more slowly, so this is a '
            'reasonable first estimate, not a measured failure rate. Rated life is '
            '${NumberFormat.decimalPattern().format(AppConfig.ratedLifeHours)} h to 70% light output (L70), '
            'projected from the last 30 days of use.',
            style: Txt.body(color: Palette.textFaint, size: 12.5),
          ),
        ),
      ],
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.smart, required this.reference});

  final List<LampWear> smart;
  final LampWear reference;

  @override
  Widget build(BuildContext context) {
    double avg(Iterable<double> xs) => xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;

    final smartWear = avg(smart.map((l) => l.dailyWear()));
    final refWear = reference.dailyWear();
    final smartYears = smartWear > 0 ? AppConfig.ratedLifeHours / smartWear / 365.25 : null;
    final refYears = refWear > 0 ? AppConfig.ratedLifeHours / refWear / 365.25 : null;
    final smartOn = avg(smart.map((l) => l.days.isEmpty ? 0.0 : l.onHours / l.days.length));
    final level = avg(smart.map((l) => l.averageLevel));
    final ratio = smartWear > 0 ? refWear / smartWear : null;

    return Panel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Expected life of a lamp at current use', style: Txt.label()),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _LifeFigure(
                  title: 'Smart lamps',
                  years: smartYears,
                  color: Palette.sodium,
                  note: '${smartWear.toStringAsFixed(1)} full-power h a day',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _LifeFigure(
                  title: 'Conventional',
                  years: refYears,
                  color: Palette.text,
                  note: '${refWear.toStringAsFixed(1)} full-power h a day',
                ),
              ),
            ],
          ),
          if (ratio != null) ...[
            const SizedBox(height: 18),
            const Divider(),
            const SizedBox(height: 14),
            Text(
              ratio >= 1
                  ? 'Smart lamps need replacing ${ratio.toStringAsFixed(1)}× less often.'
                  : 'Smart lamps are wearing ${(1 / ratio).toStringAsFixed(1)}× faster.',
              style: Txt.title(size: 16),
            ),
            const SizedBox(height: 4),
            Text(
              'They are on ${smartOn.toStringAsFixed(1)} h a day, longer than the conventional lamp '
              'because they also light up for rain in daylight, but they average '
              '${(level * 100).round()}% output while on.',
              style: Txt.body(color: Palette.textMuted, size: 13.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _LifeFigure extends StatelessWidget {
  const _LifeFigure({required this.title, required this.years, required this.color, required this.note});

  final String title;
  final double? years;
  final Color color;
  final String note;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Txt.body(weight: FontWeight.w600, size: 14)),
        const SizedBox(height: 8),
        years == null
            ? Text('Not enough data', style: Txt.body(color: Palette.textMuted))
            : Readout(years!.toStringAsFixed(1), 'years', size: 34, color: color),
        const SizedBox(height: 6),
        Text(note, style: Txt.label(color: Palette.textFaint).copyWith(fontSize: 11.5)),
      ],
    );
  }
}

class _WearChart extends StatelessWidget {
  const _WearChart({required this.smart, required this.reference});

  final List<LampWear> smart;
  final LampWear reference;

  @override
  Widget build(BuildContext context) {
    // Average the smart lamps per day; the reference lamp as is.
    final smartByDay = <DateTime, List<double>>{};
    for (final l in smart) {
      for (final d in l.days) {
        smartByDay.putIfAbsent(d.day, () => []).add(d.fullPowerHours);
      }
    }
    final days = smartByDay.keys.toList()..sort();
    if (days.isEmpty) return const SizedBox.shrink();
    final first = days.first;
    double x(DateTime d) => d.difference(first).inHours / 24.0;
    final maxX = math.max(1.0, x(days.last));

    final smartSpots = [
      for (final d in days) FlSpot(x(d), smartByDay[d]!.reduce((a, b) => a + b) / smartByDay[d]!.length),
    ];
    final refSpots = [for (final d in reference.days) FlSpot(x(d.day), d.fullPowerHours)];
    final style = Txt.readout(10.5, color: Palette.textFaint, weight: FontWeight.w400);
    final dateFmt = DateFormat('d MMM');

    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Wear per day', style: Txt.title(size: 15)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            children: [
              _key('Smart lamps (average)', Palette.sodium),
              _key('Conventional', Palette.reference),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 170,
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: maxX,
                minY: 0,
                maxY: 16,
                clipData: const FlClipData.all(),
                borderData: FlBorderData(show: false),
                gridData: FlGridData(
                  drawVerticalLine: false,
                  horizontalInterval: 4,
                  getDrawingHorizontalLine: (_) => const FlLine(color: Palette.line, strokeWidth: 1),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 40,
                      interval: 4,
                      getTitlesWidget: (v, meta) =>
                          SideTitleWidget(meta: meta, child: Text('${v.toInt()} h', style: style)),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 24,
                      interval: maxX / 4,
                      getTitlesWidget: (v, meta) {
                        if (v >= maxX - 1) return const SizedBox.shrink();
                        return SideTitleWidget(
                          meta: meta,
                          child: Text(dateFmt.format(first.add(Duration(hours: (v * 24).round()))), style: style),
                        );
                      },
                    ),
                  ),
                ),
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => Palette.surfaceRaised,
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItems: (spots) => [
                      for (final (i, s) in spots.indexed)
                        LineTooltipItem(
                          '${i == 0 ? '${dateFmt.format(first.add(Duration(hours: (s.x * 24).round())))}\n' : ''}'
                          '${s.y.toStringAsFixed(1)} h',
                          Txt.readout(11.5, color: s.bar.color ?? Palette.text, weight: FontWeight.w400),
                        ),
                    ],
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: refSpots,
                    color: Palette.reference,
                    barWidth: 1.5,
                    dashArray: const [4, 4],
                    dotData: const FlDotData(show: false),
                  ),
                  LineChartBarData(
                    spots: smartSpots,
                    color: Palette.sodium,
                    barWidth: 2,
                    dotData: const FlDotData(show: false),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _key(String label, Color color) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 12, height: 2.5, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(label, style: Txt.label(color: Palette.textMuted).copyWith(fontSize: 11.5)),
        ],
      );
}

class _LampWearRow extends StatelessWidget {
  const _LampWearRow({required this.wear});

  final LampWear wear;

  @override
  Widget build(BuildContext context) {
    final n = NumberFormat.decimalPattern();
    final replace = wear.replaceBy;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(wear.lamp, style: Txt.body(weight: FontWeight.w600)),
                    Text(wear.isReference ? 'Reference, conventional' : 'Adaptive',
                        style: Txt.label(color: Palette.textFaint)),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('Replace by', style: Txt.label(color: Palette.textFaint).copyWith(fontSize: 11.5)),
                  Text(
                    replace == null ? '—' : DateFormat('MMM yyyy').format(replace),
                    style: Txt.readout(15),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: wear.lifeUsed.clamp(0.0, 1.0),
              minHeight: 3,
              backgroundColor: Palette.line,
              color: wear.isReference ? Palette.reference : Palette.sodium,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${(wear.lifeUsed * 100).toStringAsFixed(1)}% of rated life used',
                  style: Txt.label(color: Palette.textMuted),
                ),
              ),
              Text(
                '${n.format(wear.fullPowerHours.round())} h full power',
                style: Txt.readout(11.5, color: Palette.textFaint, weight: FontWeight.w400),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${n.format(wear.onHours.round())} h switched on',
              style: Txt.readout(11.5, color: Palette.textFaint, weight: FontWeight.w400),
            ),
          ),
        ],
      ),
    );
  }
}
