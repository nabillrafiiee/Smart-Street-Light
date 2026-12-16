import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'repository.dart';
import 'screens/shell.dart';
import 'theme.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final ofl = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['IBM Plex'], ofl);
  });
  if (AppConfig.isConfigured) {
    await Supabase.initialize(url: AppConfig.supabaseUrl, publishableKey: AppConfig.supabaseKey);
  }
  runApp(const StreetLightApp());
}

class StreetLightApp extends StatelessWidget {
  const StreetLightApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Street Light Monitor',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: AppConfig.isConfigured
          ? Shell(repo: TelemetryRepository(Supabase.instance.client, AppConfig.deviceId))
          : const Scaffold(
              body: MessageView(
                icon: Icons.settings_outlined,
                title: 'Not connected to Supabase',
                body: 'Set SUPABASE_URL and SUPABASE_KEY in lib/config.dart, '
                    'or pass them with --dart-define when running the app.',
              ),
            ),
    );
  }
}
