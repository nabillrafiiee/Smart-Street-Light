import 'dart:async';

import 'package:flutter/material.dart';

import '../config.dart';
import '../models.dart';
import '../repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'alerts_screen.dart';
import 'history_screen.dart';
import 'live_screen.dart';
import 'maintenance_screen.dart';

/// Owns the live subscription so every tab sees the same latest reading.
class Shell extends StatefulWidget {
  const Shell({super.key, required this.repo});

  final TelemetryRepository repo;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  DeviceInfo? _device;
  Reading? _reading;
  Object? _error;
  bool _waiting = true;
  StreamSubscription<Reading?>? _sub;

  @override
  void initState() {
    super.initState();
    _connect();
    widget.repo.device().then((d) {
      if (mounted) setState(() => _device = d);
    }, onError: (_) {});
  }

  void _connect() {
    _sub?.cancel();
    setState(() {
      _error = null;
      _waiting = _reading == null;
    });
    _sub = widget.repo.latest().listen(
      (r) => setState(() {
        _reading = r ?? _reading;
        _waiting = false;
        _error = null;
      }),
      onError: (Object e) => setState(() {
        _error = e;
        _waiting = false;
      }),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final faults = _reading?.faultyLamps.length ?? 0;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tab,
          children: [
            _live(),
            HistoryScreen(repo: widget.repo),
            MaintenanceScreen(repo: widget.repo),
            AlertsScreen(repo: widget.repo, reading: _reading),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Palette.line))),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            const NavigationDestination(icon: Icon(Icons.wb_twilight_outlined), selectedIcon: Icon(Icons.wb_twilight), label: 'Live'),
            const NavigationDestination(icon: Icon(Icons.show_chart), label: 'History'),
            const NavigationDestination(icon: Icon(Icons.build_outlined), selectedIcon: Icon(Icons.build), label: 'Maintenance'),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: faults > 0,
                label: Text('$faults'),
                backgroundColor: Palette.fault,
                child: const Icon(Icons.notifications_none),
              ),
              selectedIcon: Badge(
                isLabelVisible: faults > 0,
                label: Text('$faults'),
                backgroundColor: Palette.fault,
                child: const Icon(Icons.notifications),
              ),
              label: 'Alerts',
            ),
          ],
        ),
      ),
    );
  }

  Widget _live() {
    if (_reading != null) {
      return Column(
        children: [
          if (_error != null) _ConnectionStrip(onRetry: _connect),
          Expanded(child: LiveScreen(reading: _reading!, device: _device)),
        ],
      );
    }
    if (_error != null) {
      return MessageView(
        icon: Icons.cloud_off_outlined,
        title: 'Can\'t reach Supabase',
        body: '$_error',
        action: OutlinedButton(onPressed: _connect, child: const Text('Try again')),
      );
    }
    if (_waiting) {
      return const Center(
        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Palette.textMuted)),
      );
    }
    return MessageView(
      icon: Icons.sensors_off_outlined,
      title: 'Waiting for ${_device?.name ?? AppConfig.deviceId}',
      body: 'No readings yet. Power on the ESP32 and check that its Serial monitor shows '
          '"Supabase: last HTTP 204". This screen updates by itself when the first reading arrives.',
    );
  }
}

class _ConnectionStrip extends StatelessWidget {
  const _ConnectionStrip({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: Palette.surfaceRaised,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Row(
        children: [
          Expanded(child: Text('Live updates interrupted', style: Txt.label())),
          TextButton(onPressed: onRetry, child: const Text('Reconnect')),
        ],
      ),
    );
  }
}
