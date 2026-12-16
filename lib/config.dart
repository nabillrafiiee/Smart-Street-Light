/// Connection settings. Override at build time with
/// `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...`.
///
/// The key is a Supabase *publishable* key: it is safe to ship in the app,
/// because the database only allows reading telemetry with it.
abstract final class AppConfig {
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://carbfeudcqmjtozxmxyo.supabase.co',
  );
  static const supabaseKey = String.fromEnvironment(
    'SUPABASE_KEY',
    defaultValue: 'sb_publishable_R-wFmw2xcQPen1O-Itkc6g_OXZFgBsS',
  );
  static const deviceId = String.fromEnvironment(
    'DEVICE_ID',
    defaultValue: 'pole-01',
  );

  /// The ESP32 uploads every 5 s. After this long without a reading the
  /// pole is shown as offline.
  static const staleAfter = Duration(seconds: 20);

  /// LED rated life to 70% light output (L70) at full drive. 50,000 h is a
  /// common rating for LED street lights; change it to match your LEDs.
  static const ratedLifeHours = 50000.0;

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
}
