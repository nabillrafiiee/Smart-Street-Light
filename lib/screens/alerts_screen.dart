import 'package:flutter/material.dart';

import '../format.dart';
import '../models.dart';
import '../repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, required this.repo, required this.reading});

  final TelemetryRepository repo;
  final Reading? reading;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  late final Stream<List<DeviceEvent>> _events = widget.repo.events();

  @override
  Widget build(BuildContext context) {
    final reading = widget.reading;
    return StreamBuilder<List<DeviceEvent>>(
      stream: _events,
      builder: (context, snap) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Alerts', style: Txt.title(size: 24)),
                  const SectionHeader('Right now'),
                  _CurrentState(reading: reading),
                  ..._log(snap),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _log(AsyncSnapshot<List<DeviceEvent>> snap) {
    if (snap.hasError) {
      return [
        const SectionHeader('Log'),
        Text('Could not load the log: ${snap.error}', style: Txt.body(color: Palette.textMuted)),
      ];
    }
    if (!snap.hasData) return const [];
    final events = snap.data!;
    if (events.isEmpty) {
      return [
        const SectionHeader('Log'),
        Text('Nothing logged yet. Faults, recoveries and restarts will appear here.',
            style: Txt.body(color: Palette.textMuted)),
      ];
    }

    // Group by calendar day, newest first.
    final byDay = <String, List<DeviceEvent>>{};
    for (final e in events) {
      byDay.putIfAbsent(Fmt.day(e.createdAt), () => []).add(e);
    }
    return [
      for (final entry in byDay.entries) ...[
        SectionHeader(entry.key, trailing: '${entry.value.length} ${entry.value.length == 1 ? 'event' : 'events'}'),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (i, e) in entry.value.indexed) ...[
                if (i > 0) const Divider(indent: 48),
                _EventRow(event: e),
              ],
            ],
          ),
        ),
      ],
    ];
  }
}

class _CurrentState extends StatelessWidget {
  const _CurrentState({required this.reading});

  final Reading? reading;

  @override
  Widget build(BuildContext context) {
    final r = reading;
    if (r == null) {
      return Panel(child: Text('No readings from the pole yet.', style: Txt.body(color: Palette.textMuted)));
    }
    final faulty = r.faultyLamps;
    if (faulty.isEmpty) {
      return Panel(
        child: Row(
          children: [
            const Icon(Icons.check_circle_outline, color: Palette.ok, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text('All ${r.lamps.length} lamps working', style: Txt.body(weight: FontWeight.w600)),
            ),
            Text(Fmt.time(r.createdAt), style: Txt.readout(12, color: Palette.textFaint, weight: FontWeight.w400)),
          ],
        ),
      );
    }
    return Panel(
      borderColor: Palette.fault.withValues(alpha: 0.45),
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, lamp) in faulty.indexed) ...[
            if (i > 0) const Divider(indent: 48),
            _Row(
              icon: Icons.error_outline,
              iconColor: Palette.fault,
              title: '${lamp.name}: ${lamp.fault.title.toLowerCase()}',
              subtitle: lamp.fault.explanation,
            ),
          ],
        ],
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.event});

  final DeviceEvent event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final lamp = e.lamp ?? 'Lamp';
    return switch (e.kind) {
      EventKind.fault => _Row(
          icon: Icons.error_outline,
          iconColor: Palette.fault,
          title: '$lamp: ${e.fault.title.toLowerCase()}',
          subtitle: e.fault.explanation,
          time: e.createdAt,
        ),
      EventKind.recovered => _Row(
          icon: Icons.check_circle_outline,
          iconColor: Palette.ok,
          title: '$lamp back to normal',
          subtitle: 'Cleared: ${e.fault.title.toLowerCase()}',
          time: e.createdAt,
        ),
      EventKind.boot => _Row(
          icon: Icons.restart_alt,
          iconColor: Palette.textMuted,
          title: 'Controller restarted',
          subtitle: 'Energy and vehicle counters started from zero.',
          time: e.createdAt,
        ),
    };
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.iconColor, required this.title, required this.subtitle, this.time});

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final DateTime? time;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, color: iconColor, size: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Txt.body(weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle, style: Txt.body(color: Palette.textMuted, size: 13)),
              ],
            ),
          ),
          if (time != null) ...[
            const SizedBox(width: 12),
            Text(Fmt.time(time!), style: Txt.readout(12, color: Palette.textFaint, weight: FontWeight.w400)),
          ],
        ],
      ),
    );
  }
}
