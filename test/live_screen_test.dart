import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_street_light/models.dart';
import 'package:smart_street_light/screens/live_screen.dart';
import 'package:smart_street_light/theme.dart';

import 'sample.dart';

Widget _host(Reading r) => MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: LiveScreen(reading: r, device: const DeviceInfo(id: 'pole-01', name: 'Pole 01', location: 'UNITEN prototype')),
      ),
    );

void main() {
  testWidgets('shows output, reason and every lamp', (tester) async {
    tester.view.physicalSize = const Size(1170, 4000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(sampleReading()));

    expect(find.text('Pole 01'), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('Night, light traffic'), findsOneWidget);
    for (final name in ['Lamp 1', 'Lamp 2', 'Lamp 3', 'Lamp B']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('Lane 3'), findsOneWidget);
    expect(find.textContaining('No current'), findsNothing);
  });

  testWidgets('a lamp fault is called out at the top', (tester) async {
    tester.view.physicalSize = const Size(1170, 4000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(sampleReading(lamp2Fault: 'NO_CURRENT')));

    expect(find.text('Lamp 2: no current'), findsOneWidget);
  });

  testWidgets('an old reading is marked offline', (tester) async {
    tester.view.physicalSize = const Size(1170, 4000);
    addTearDown(tester.view.reset);

    final old = DateTime.now().subtract(const Duration(minutes: 5));
    await tester.pumpWidget(_host(sampleReading(at: old)));

    expect(find.text('Offline'), findsOneWidget);
    expect(find.textContaining('No data for 5 min'), findsOneWidget);
  });
}
