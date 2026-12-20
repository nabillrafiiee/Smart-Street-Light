import 'package:flutter/material.dart';

import '../config.dart';
import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class LiveScreen extends StatelessWidget {
  const LiveScreen({super.key, required this.reading, required this.device});

  final Reading reading;
  final DeviceInfo? device;

  @override
  Widget build(BuildContext context) {
    final r = reading;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(reading: r, device: device),
              for (final lamp in r.faultyLamps) ...[
                const SizedBox(height: 12),
                _FaultNotice(lamp: lamp),
              ],
              const SizedBox(height: 16),
              _OutputPanel(reading: r),
              const SizedBox(height: 10),
              _Conditions(reading: r),
              SectionHeader('Lamps', trailing: 'at ${Fmt.time(r.createdAt)}'),
              _LampsPanel(reading: r),
              SectionHeader('Traffic', trailing: '${Fmt.count(r.vehiclesTotal)} vehicles counted'),
              _LanesPanel(reading: r),
              const SectionHeader('Energy'),
              _EnergyPanel(reading: r),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

class _Header extends StatelessWidget {
  const _Header({required this.reading, required this.device});

  final Reading reading;
  final DeviceInfo? device;

  @override
  Widget build(BuildContext context) {
    return EverySecond(builder: (context, now) {
      final age = now.difference(reading.createdAt);
      final live = age < AppConfig.staleAfter;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(device?.name ?? AppConfig.deviceId, style: Txt.title(size: 24)),
                    if (device?.location != null || reading.simulated) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (device?.location case final location?) ...[
                            Flexible(
                              child: Text(
                                location,
                                style: Txt.body(color: Palette.textMuted, size: 13.5),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (reading.simulated) const SizedBox(width: 8),
                          ],
                          if (reading.simulated) const SimulatedTag(),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: Palette.line),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Dot(live ? Palette.ok : Palette.textFaint, size: 7),
                    const SizedBox(width: 7),
                    Text(live ? 'Live' : 'Offline', style: Txt.label(color: live ? Palette.text : Palette.textMuted)),
                  ],
                ),
              ),
            ],
          ),
          if (!live) ...[
            const SizedBox(height: 12),
            Text(
              'No data for ${Fmt.duration(age)}. Showing the last reading, from ${Fmt.day(reading.createdAt).toLowerCase()} at ${Fmt.time(reading.createdAt)}.',
              style: Txt.body(color: Palette.textMuted, size: 13.5),
            ),
          ],
        ],
      );
    });
  }
}

class _FaultNotice extends StatelessWidget {
  const _FaultNotice({required this.lamp});

  final LampReading lamp;

  @override
  Widget build(BuildContext context) {
    return Panel(
      borderColor: Palette.fault.withValues(alpha: 0.45),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, color: Palette.fault, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${lamp.name}: ${lamp.fault.title.toLowerCase()}', style: Txt.body(weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(lamp.fault.explanation, style: Txt.body(color: Palette.textMuted, size: 13.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _OutputPanel extends StatelessWidget {
  const _OutputPanel({required this.reading});

  final Reading reading;

  @override
  Widget build(BuildContext context) {
    final on = reading.brightness > 0;
    return Panel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Smart lamp output', style: Txt.label()),
          const SizedBox(height: 10),
          Readout('${reading.brightness}', '%', size: 60, color: on ? Palette.sodium : Palette.textMuted),
          const SizedBox(height: 14),
          Text(reading.headline, style: Txt.title(size: 18)),
          const SizedBox(height: 4),
          Text(reading.reason, style: Txt.body(color: Palette.textMuted, size: 13.5)),
          const SizedBox(height: 22),
          _DimmingLadder(current: reading.step),
        ],
      ),
    );
  }
}

/// The five brightness levels from the firmware, with the current one lit.
class _DimmingLadder extends StatelessWidget {
  const _DimmingLadder({required this.current});

  final DimmingStep current;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, step) in DimmingStep.values.indexed) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(child: _rung(step)),
        ],
      ],
    );
  }

  Widget _rung(DimmingStep step) {
    final isCurrent = step == current;
    final barColor = isCurrent ? Palette.sodium : Palette.line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(height: 5, decoration: BoxDecoration(color: barColor, borderRadius: BorderRadius.circular(3))),
        const SizedBox(height: 8),
        Text('${step.percent}%', style: Txt.readout(13, color: isCurrent ? Palette.text : Palette.textFaint)),
        const SizedBox(height: 3),
        Text(
          step.trigger,
          style: Txt.label(color: isCurrent ? Palette.textMuted : Palette.textFaint).copyWith(fontSize: 11),
          maxLines: 2,
        ),
      ],
    );
  }
}

class _Conditions extends StatelessWidget {
  const _Conditions({required this.reading});

  final Reading reading;

  @override
  Widget build(BuildContext context) {
    final r = reading;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _ConditionTile(
              icon: r.isNight ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
              label: 'Ambient',
              value: r.isNight ? 'Night' : 'Day',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ConditionTile(
              icon: Icons.water_drop_outlined,
              iconColor: r.isRaining ? Palette.rain : null,
              label: 'Rain',
              value: r.isRaining ? 'Raining' : 'Dry',
              detail: 'Sensor ${r.rainLevel}',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ConditionTile(
              icon: Icons.directions_car_outlined,
              label: 'Lanes busy',
              value: '${r.activeLanes} of ${r.lanes.length}',
            ),
          ),
        ],
      ),
    );
  }
}

class _ConditionTile extends StatelessWidget {
  const _ConditionTile({required this.icon, required this.label, required this.value, this.detail, this.iconColor});

  final IconData icon;
  final Color? iconColor;
  final String label;
  final String value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: iconColor ?? Palette.textMuted),
          const SizedBox(height: 14),
          Text(label, style: Txt.label()),
          const SizedBox(height: 2),
          Text(value, style: Txt.body(weight: FontWeight.w600, size: 15.5)),
          if (detail != null) Text(detail!, style: Txt.label(color: Palette.textFaint).copyWith(fontSize: 11.5)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _LampsPanel extends StatelessWidget {
  const _LampsPanel({required this.reading});

  final Reading reading;

  @override
  Widget build(BuildContext context) {
    final lamps = reading.lamps;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, lamp) in lamps.indexed) ...[
            if (i > 0) const Divider(indent: 16, endIndent: 16),
            _LampRow(lamp: lamp, isReference: i == 3),
          ],
        ],
      ),
    );
  }
}

class _LampRow extends StatelessWidget {
  const _LampRow({required this.lamp, required this.isReference});

  final LampReading lamp;
  final bool isReference;

  @override
  Widget build(BuildContext context) {
    final power = Fmt.power(lamp.powerMw);
    final lit = lamp.setting > 0;
    final role = isReference ? 'Reference, conventional' : 'Adaptive';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        children: [
          Row(
            children: [
              _LampGlyph(setting: lamp.setting, fault: lamp.hasFault),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(lamp.name, style: Txt.body(weight: FontWeight.w600)),
                    Text(
                      lamp.hasFault ? lamp.fault.title : role,
                      style: Txt.label(color: lamp.hasFault ? Palette.fault : Palette.textFaint),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Readout('${lamp.setting}', '%', size: 18, color: lit ? Palette.text : Palette.textMuted),
                  const SizedBox(height: 4),
                  Text(
                    '${lamp.currentMa.toStringAsFixed(2)} mA  ${lamp.voltageV.toStringAsFixed(2)} V  ${power.value} ${power.unit}',
                    style: Txt.readout(11.5, color: Palette.textFaint, weight: FontWeight.w400),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: lamp.setting / 100,
              minHeight: 3,
              backgroundColor: Palette.line,
              color: lamp.hasFault ? Palette.fault : Palette.sodium,
            ),
          ),
        ],
      ),
    );
  }
}

/// A small lamp head that glows in proportion to its setting.
class _LampGlyph extends StatelessWidget {
  const _LampGlyph({required this.setting, required this.fault});

  final int setting;
  final bool fault;

  @override
  Widget build(BuildContext context) {
    final glow = setting / 100;
    return SizedBox(
      width: 26,
      height: 26,
      child: Center(
        child: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fault
                ? Colors.transparent
                : Color.lerp(Palette.surfaceRaised, Palette.sodium, 0.25 + glow * 0.75),
            border: Border.all(color: fault ? Palette.fault : Colors.transparent, width: 1.5),
            boxShadow: [
              if (!fault && setting > 0)
                BoxShadow(color: Palette.sodium.withValues(alpha: 0.45 * glow), blurRadius: 10 * glow, spreadRadius: 1),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _LanesPanel extends StatelessWidget {
  const _LanesPanel({required this.reading});

  final Reading reading;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, lane) in reading.lanes.indexed) ...[
              if (i > 0) const VerticalDivider(width: 1),
              Expanded(child: _Lane(index: i + 1, lane: lane)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Lane extends StatelessWidget {
  const _Lane({required this.index, required this.lane});

  final int index;
  final LaneReading lane;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Lane $index', style: Txt.label()),
          const SizedBox(height: 10),
          Readout(Fmt.count(lane.count), '', size: 26),
          Text('vehicles', style: Txt.label(color: Palette.textFaint)),
          const SizedBox(height: 14),
          Row(
            children: [
              Dot(lane.active ? Palette.text : Palette.line, size: 6),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  lane.active ? 'Occupied' : 'Clear',
                  style: Txt.label(color: lane.active ? Palette.text : Palette.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            lane.distanceCm >= 0 ? '${lane.distanceCm} cm' : 'Out of range',
            style: Txt.readout(11.5, color: Palette.textFaint, weight: FontWeight.w400),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _EnergyPanel extends StatelessWidget {
  const _EnergyPanel({required this.reading});

  final Reading reading;

  @override
  Widget build(BuildContext context) {
    final r = reading;
    final smart = Fmt.energy(r.smartWh);
    final base = Fmt.energy(r.conventionalWh);
    final saving = r.savingPercent;
    final co2 = Fmt.co2(r.co2SavedGrams);
    final maxWh = [r.smartWh, r.conventionalWh, 1e-9].reduce((a, b) => a > b ? a : b);

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _EnergyBar(label: 'Smart lamps (3)', value: smart, fraction: r.smartWh / maxWh, color: Palette.sodium),
          const SizedBox(height: 14),
          _EnergyBar(
            label: 'Conventional equivalent (Lamp B × 3)',
            value: base,
            fraction: r.conventionalWh / maxWh,
            color: Palette.reference,
          ),
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Energy saved',
                  child: saving == null
                      ? Text('Waiting for night', style: Txt.body(color: Palette.textMuted))
                      : Readout(saving.toStringAsFixed(1), '%', size: 26),
                ),
              ),
              Expanded(
                child: _Stat(
                  label: 'CO₂ avoided',
                  child: Readout(co2.value, co2.unit, size: 26),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Since the controller started ${Fmt.duration(r.uptime)} ago. '
            'Counters reset when it restarts. CO₂ uses the Peninsular Malaysia grid factor of 0.740 kg per kWh.',
            style: Txt.body(color: Palette.textFaint, size: 12.5),
          ),
        ],
      ),
    );
  }
}

class _EnergyBar extends StatelessWidget {
  const _EnergyBar({required this.label, required this.value, required this.fraction, required this.color});

  final String label;
  final ({String value, String unit}) value;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: Text(label, style: Txt.label())),
            Readout(value.value, value.unit, size: 15),
          ],
        ),
        const SizedBox(height: 7),
        LayoutBuilder(
          builder: (context, c) => Stack(
            children: [
              Container(height: 8, decoration: BoxDecoration(color: Palette.line, borderRadius: BorderRadius.circular(4))),
              Container(
                height: 8,
                width: c.maxWidth * fraction.clamp(0.0, 1.0),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(label, style: Txt.label()), const SizedBox(height: 6), child],
      );
}
