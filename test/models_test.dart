import 'package:flutter_test/flutter_test.dart';
import 'package:smart_street_light/format.dart';
import 'package:smart_street_light/models.dart';

import 'sample.dart';

void main() {
  group('Reading', () {
    test('parses a row from Supabase', () {
      final r = sampleReading();
      expect(r.lamps, hasLength(4));
      expect(r.lanes, hasLength(3));
      expect(r.activeLanes, 1);
      expect(r.vehiclesTotal, 14 + 23 + 32);
      expect(r.referenceLamp!.name, 'Lamp B');
      expect(r.uptime, const Duration(hours: 3, minutes: 12));
    });

    test('dimming step follows the firmware rules', () {
      expect(sampleReading(night: false).step, DimmingStep.off);
      expect(sampleReading(night: false, rain: true).step, DimmingStep.full);
      expect(sampleReading(rain: true, lanesActive: [false, false, false]).step, DimmingStep.full);
      expect(sampleReading(lanesActive: [false, false, false]).step, DimmingStep.low);
      expect(sampleReading(lanesActive: [true, false, false]).step, DimmingStep.medium);
      expect(sampleReading(lanesActive: [true, true, false]).step, DimmingStep.high);
      expect(sampleReading(lanesActive: [true, true, true]).step, DimmingStep.full);
    });

    test('step percent matches the brightness the controller reports', () {
      for (final lanes in [
        [false, false, false],
        [true, false, false],
        [true, true, false],
        [true, true, true],
      ]) {
        final r = sampleReading(lanesActive: lanes);
        expect(r.step.percent, r.brightness);
      }
    });

    test('energy saving and CO2', () {
      final r = sampleReading();
      expect(r.savingPercent, closeTo((0.0251 - 0.0129) / 0.0251 * 100, 1e-9));
      expect(r.co2SavedGrams, closeTo((0.0251 - 0.0129) * 0.740, 1e-9));
    });

    test('no saving figure before the reference lamp has used energy', () {
      final row = sampleRow()..['conventional_wh'] = 0;
      expect(Reading.fromJson(row).savingPercent, isNull);
    });

    test('faults are picked up per lamp', () {
      final r = sampleReading(lamp2Fault: 'NO_CURRENT');
      expect(r.faultyLamps.map((l) => l.name), ['Lamp 2']);
      expect(r.faultyLamps.single.fault, LampFault.noCurrent);
      expect(LampFault.parse('STUCK_ON'), LampFault.stuckOn);
      expect(LampFault.parse('anything else'), LampFault.ok);
    });
  });

  group('Fmt', () {
    test('energy switches to mWh below 1 Wh', () {
      expect(Fmt.energy(0.0129), (value: '12.9', unit: 'mWh'));
      expect(Fmt.energy(0.0042), (value: '4.20', unit: 'mWh'));
      expect(Fmt.energy(2.5), (value: '2.50', unit: 'Wh'));
    });

    test('durations', () {
      expect(Fmt.duration(const Duration(seconds: 4)), '4 s');
      expect(Fmt.duration(const Duration(minutes: 3)), '3 min');
      expect(Fmt.duration(const Duration(hours: 3, minutes: 12)), '3 h 12 min');
      expect(Fmt.duration(const Duration(days: 2, hours: 5)), '2 d 5 h');
    });
  });

  group('LampWear', () {
    List<LampDay> days(int n, double fullHours) => [
          for (var i = 0; i < n; i++)
            LampDay(
              day: DateTime(2026, 6, 1).add(Duration(days: i)),
              lampIndex: 0,
              lamp: 'Lamp 1',
              onHours: 12,
              fullPowerHours: fullHours,
              energyWh: 0,
              simulated: true,
            ),
        ];

    test('life in years follows daily full-power hours', () {
      final w = LampWear(lampIndex: 0, lamp: 'Lamp 1', days: days(40, 10), ratedLifeHours: 36525);
      expect(w.dailyWear(), 10);
      expect(w.lifeYears, closeTo(10, 1e-9));
      expect(w.averageLevel, closeTo(10 / 12, 1e-9));
      expect(w.lifeUsed, closeTo(400 / 36525, 1e-9));
    });

    test('half the drive level means twice the life', () {
      final full = LampWear(lampIndex: 3, lamp: 'Lamp B', days: days(30, 12), ratedLifeHours: 50000);
      final half = LampWear(lampIndex: 0, lamp: 'Lamp 1', days: days(30, 6), ratedLifeHours: 50000);
      expect(half.lifeYears! / full.lifeYears!, closeTo(2, 1e-9));
    });

    test('no use means no projection', () {
      final w = LampWear(lampIndex: 0, lamp: 'Lamp 1', days: days(5, 0), ratedLifeHours: 50000);
      expect(w.lifeYears, isNull);
      expect(w.replaceBy, isNull);
    });
  });
}
