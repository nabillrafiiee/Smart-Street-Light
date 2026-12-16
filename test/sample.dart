import 'package:smart_street_light/models.dart';

/// A reading shaped exactly like a row from public.readings.
Map<String, dynamic> sampleRow({
  bool night = true,
  bool rain = false,
  List<bool> lanesActive = const [true, false, false],
  String lamp2Fault = 'OK',
  DateTime? at,
}) {
  final active = lanesActive.where((a) => a).length;
  final brightness = !night && !rain
      ? 0
      : rain
          ? 100
          : const [30, 60, 80, 100][active];
  Map<String, dynamic> lamp(String name, int setting, double ma, String fault) => {
        'name': name,
        'setting': setting,
        'current_ma': ma,
        'voltage_v': 3.29,
        'power_mw': ma * 3.29,
        'energy_wh': 0.0042,
        'fault': fault,
        'glitches': 0,
      };
  return {
    'id': 1,
    'device_id': 'pole-01',
    'created_at': (at ?? DateTime.now()).toUtc().toIso8601String(),
    'uptime_s': 3 * 3600 + 12 * 60,
    'mode': 'NIGHT - MEDIUM TRAFFIC',
    'is_night': night,
    'is_raining': rain,
    'rain_level': rain ? 1480 : 4012,
    'brightness': brightness,
    'lanes': [
      for (final (i, a) in lanesActive.indexed) {'distance_cm': a ? 12 : -1, 'active': a, 'count': 14 + i * 9},
    ],
    'lamps': [
      lamp('Lamp 1', brightness, 1.52, 'OK'),
      lamp('Lamp 2', brightness, lamp2Fault == 'OK' ? 1.49 : 0.02, lamp2Fault),
      lamp('Lamp 3', brightness, 1.55, 'OK'),
      lamp('Lamp B', night ? 100 : 0, night ? 2.51 : 0, 'OK'),
    ],
    'smart_wh': 0.0129,
    'conventional_wh': 0.0251,
  };
}

Reading sampleReading({
  bool night = true,
  bool rain = false,
  List<bool> lanesActive = const [true, false, false],
  String lamp2Fault = 'OK',
  DateTime? at,
}) =>
    Reading.fromJson(sampleRow(night: night, rain: rain, lanesActive: lanesActive, lamp2Fault: lamp2Fault, at: at));
