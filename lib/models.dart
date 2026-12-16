/// Data shapes that mirror the Supabase tables in
/// supabase/migrations/20261216000000_init.sql.
library;

/// Peninsular Malaysia grid, Energy Commission 2024 (same as the firmware).
const co2GramsPerWh = 0.740;

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

enum LampFault {
  ok,
  noCurrent,
  stuckOn,
  sensorMissing;

  static LampFault parse(String? code) => switch (code) {
        'NO_CURRENT' => noCurrent,
        'STUCK_ON' => stuckOn,
        'SENSOR_MISSING' => sensorMissing,
        _ => ok,
      };

  String get title => switch (this) {
        ok => 'Working',
        noCurrent => 'No current',
        stuckOn => 'Stuck on',
        sensorMissing => 'Sensor missing',
      };

  String get explanation => switch (this) {
        ok => 'Drawing current as expected.',
        noCurrent => 'Switched on but drawing no current. Likely an open circuit or a burnt-out LED.',
        stuckOn => 'Switched off but still drawing current. Check the driver transistor.',
        sensorMissing => 'The INA219 on this lamp did not respond at start-up. Check the I²C wiring.',
      };
}

class LampReading {
  const LampReading({
    required this.name,
    required this.setting,
    required this.currentMa,
    required this.voltageV,
    required this.powerMw,
    required this.energyWh,
    required this.fault,
    required this.glitches,
  });

  factory LampReading.fromJson(Map<String, dynamic> j) => LampReading(
        name: '${j['name'] ?? 'Lamp'}',
        setting: _int(j['setting']),
        currentMa: _num(j['current_ma']),
        voltageV: _num(j['voltage_v']),
        powerMw: _num(j['power_mw']),
        energyWh: _num(j['energy_wh']),
        fault: LampFault.parse(j['fault'] as String?),
        glitches: _int(j['glitches']),
      );

  final String name;
  final int setting;
  final double currentMa;
  final double voltageV;
  final double powerMw;
  final double energyWh;
  final LampFault fault;
  final int glitches;

  bool get hasFault => fault != LampFault.ok;
}

class LaneReading {
  const LaneReading({required this.distanceCm, required this.active, required this.count});

  factory LaneReading.fromJson(Map<String, dynamic> j) => LaneReading(
        distanceCm: _int(j['distance_cm']),
        active: j['active'] == true,
        count: _int(j['count']),
      );

  /// -1 when nothing was in range of the ultrasonic sensor.
  final int distanceCm;
  final bool active;
  final int count;
}

class Reading {
  const Reading({
    required this.id,
    required this.createdAt,
    required this.uptime,
    required this.isNight,
    required this.isRaining,
    required this.rainLevel,
    required this.brightness,
    required this.lanes,
    required this.lamps,
    required this.smartWh,
    required this.conventionalWh,
    this.simulated = false,
  });

  factory Reading.fromJson(Map<String, dynamic> j) => Reading(
        id: _int(j['id']),
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        uptime: Duration(seconds: _int(j['uptime_s'])),
        isNight: j['is_night'] == true,
        isRaining: j['is_raining'] == true,
        rainLevel: _int(j['rain_level']),
        brightness: _int(j['brightness']),
        lanes: [
          for (final l in (j['lanes'] as List? ?? const []))
            LaneReading.fromJson(Map<String, dynamic>.from(l as Map)),
        ],
        lamps: [
          for (final l in (j['lamps'] as List? ?? const []))
            LampReading.fromJson(Map<String, dynamic>.from(l as Map)),
        ],
        smartWh: _num(j['smart_wh']),
        conventionalWh: _num(j['conventional_wh']),
        simulated: j['simulated'] == true,
      );

  final int id;
  final DateTime createdAt;
  final Duration uptime;
  final bool isNight;
  final bool isRaining;
  final int rainLevel;
  final int brightness;
  final List<LaneReading> lanes;
  final List<LampReading> lamps;
  final double smartWh;
  final double conventionalWh;

  /// Demo data from supabase/seed_demo.sql or tools/simulate_pole.py.
  final bool simulated;

  int get activeLanes => lanes.where((l) => l.active).length;
  int get vehiclesTotal => lanes.fold(0, (sum, l) => sum + l.count);
  DateTime get bootedAt => createdAt.subtract(uptime);

  /// Lamps 1-3 dim adaptively; Lamp B (index 3) is the conventional baseline.
  List<LampReading> get smartLamps => lamps.take(3).toList();
  LampReading? get referenceLamp => lamps.length > 3 ? lamps[3] : null;
  List<LampReading> get faultyLamps => lamps.where((l) => l.hasFault).toList();

  /// Null until the reference lamp has run at night and used measurable energy.
  double? get savingPercent =>
      conventionalWh > 0.0001 ? (conventionalWh - smartWh) / conventionalWh * 100 : null;
  double get co2SavedGrams => (conventionalWh - smartWh) * co2GramsPerWh;

  /// Which step of the dimming ladder the controller chose, and why.
  /// Mirrors the decision block in the firmware.
  DimmingStep get step {
    if (!isNight && !isRaining) return DimmingStep.off;
    if (isRaining) return DimmingStep.full;
    return switch (activeLanes) {
      0 => DimmingStep.low,
      1 => DimmingStep.medium,
      2 => DimmingStep.high,
      _ => DimmingStep.full,
    };
  }

  String get headline {
    if (!isNight && !isRaining) return 'Daylight';
    if (!isNight && isRaining) return 'Rain in daylight';
    if (isRaining) return 'Night, raining';
    return switch (activeLanes) {
      0 => 'Night, road quiet',
      1 => 'Night, light traffic',
      2 => 'Night, busy road',
      _ => 'Night, heavy traffic',
    };
  }

  String get reason {
    if (!isNight && !isRaining) return 'Smart lamps off. Enough daylight and the road is dry.';
    if (isRaining) return 'Full output for visibility in rain, whatever the traffic.';
    if (activeLanes == 0) return 'No vehicles in any lane. Held at the minimum safe level.';
    return '$activeLanes of ${lanes.length} lanes have a vehicle. Brightened to match.';
  }
}

enum DimmingStep {
  off(0, 'Off', 'Day'),
  low(30, 'Low', 'No traffic'),
  medium(60, 'Medium', '1 lane'),
  high(80, 'High', '2 lanes'),
  full(100, 'Full', '3 lanes or rain');

  const DimmingStep(this.percent, this.label, this.trigger);
  final int percent;
  final String label;
  final String trigger;
}

class DeviceInfo {
  const DeviceInfo({required this.id, required this.name, this.location});

  factory DeviceInfo.fromJson(Map<String, dynamic> j) =>
      DeviceInfo(id: j['id'] as String, name: j['name'] as String, location: j['location'] as String?);

  final String id;
  final String name;
  final String? location;
}

enum EventKind { fault, recovered, boot }

class DeviceEvent {
  const DeviceEvent({
    required this.id,
    required this.createdAt,
    required this.kind,
    this.lamp,
    this.detail,
  });

  factory DeviceEvent.fromJson(Map<String, dynamic> j) => DeviceEvent(
        id: _int(j['id']),
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        kind: switch (j['kind']) {
          'fault' => EventKind.fault,
          'recovered' => EventKind.recovered,
          _ => EventKind.boot,
        },
        lamp: j['lamp'] as String?,
        detail: j['detail'] as String?,
      );

  final int id;
  final DateTime createdAt;
  final EventKind kind;
  final String? lamp;
  final String? detail;

  LampFault get fault => LampFault.parse(detail);
}

class HistoryPoint {
  const HistoryPoint({
    required this.time,
    required this.brightness,
    required this.smartPowerMw,
    required this.referencePowerMw,
    required this.vehicles,
    required this.nightShare,
    required this.rainShare,
  });

  factory HistoryPoint.fromJson(Map<String, dynamic> j) => HistoryPoint(
        time: DateTime.parse(j['bucket'] as String).toLocal(),
        brightness: _num(j['brightness']),
        smartPowerMw: _num(j['smart_power_mw']),
        referencePowerMw: _num(j['reference_power_mw']),
        vehicles: _int(j['vehicles']),
        nightShare: _num(j['night_share']),
        rainShare: _num(j['rain_share']),
      );

  final DateTime time;
  final double brightness;
  final double smartPowerMw;

  /// One conventional lamp. Multiply by 3 to compare with the 3 smart lamps.
  final double referencePowerMw;
  final int vehicles;
  final double nightShare;
  final double rainShare;
}

/// One lamp's use over one day (table public.lamp_daily).
class LampDay {
  const LampDay({
    required this.day,
    required this.lampIndex,
    required this.lamp,
    required this.onHours,
    required this.fullPowerHours,
    required this.energyWh,
    required this.simulated,
  });

  factory LampDay.fromJson(Map<String, dynamic> j) => LampDay(
        day: DateTime.parse(j['day'] as String),
        lampIndex: _int(j['lamp_index']),
        lamp: '${j['lamp']}',
        onHours: _num(j['on_hours']),
        fullPowerHours: _num(j['full_power_hours']),
        energyWh: _num(j['energy_wh']),
        simulated: j['simulated'] == true,
      );

  final DateTime day;
  final int lampIndex;
  final String lamp;
  final double onHours;

  /// Hours weighted by drive level: 10 h at 30% = 3 h.
  final double fullPowerHours;
  final double energyWh;
  final bool simulated;

  bool get isReference => lampIndex == 3;
}

/// Wear summary for one lamp, projected from its recent daily use.
class LampWear {
  LampWear({required this.lampIndex, required this.lamp, required List<LampDay> days, required this.ratedLifeHours})
      : days = (days.toList()..sort((a, b) => a.day.compareTo(b.day)));

  final int lampIndex;
  final String lamp;
  final List<LampDay> days;
  final double ratedLifeHours;

  bool get isReference => lampIndex == 3;
  double get onHours => days.fold(0, (s, d) => s + d.onHours);
  double get fullPowerHours => days.fold(0, (s, d) => s + d.fullPowerHours);
  double get lifeUsed => fullPowerHours / ratedLifeHours;

  /// Average full-power hours per day over the last [window] days.
  double dailyWear({int window = 30}) {
    final recent = days.length > window ? days.sublist(days.length - window) : days;
    if (recent.isEmpty) return 0;
    return recent.fold<double>(0, (s, d) => s + d.fullPowerHours) / recent.length;
  }

  /// Years a new lamp lasts at the current rate of use.
  double? get lifeYears {
    final w = dailyWear();
    return w > 0 ? ratedLifeHours / w / 365.25 : null;
  }

  /// When this lamp reaches its rated life at the current rate of use.
  DateTime? get replaceBy {
    final w = dailyWear();
    if (w <= 0 || days.isEmpty) return null;
    final left = (ratedLifeHours - fullPowerHours).clamp(0, ratedLifeHours);
    return days.last.day.add(Duration(hours: (left / w * 24).round()));
  }

  /// Average drive level while the lamp is on, 0..1.
  double get averageLevel => onHours > 0 ? fullPowerHours / onHours : 0;
}
