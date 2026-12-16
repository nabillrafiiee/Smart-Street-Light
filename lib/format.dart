import 'package:intl/intl.dart';

/// Number and time formatting shared by all screens.
abstract final class Fmt {
  static final _time = DateFormat('HH:mm:ss');
  static final _hm = DateFormat('HH:mm');
  static final _day = DateFormat('EEE d MMM');

  static String time(DateTime t) => _time.format(t);
  static String hm(DateTime t) => _hm.format(t);

  static String day(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(t.year, t.month, t.day);
    if (d == today) return 'Today';
    if (d == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return _day.format(t);
  }

  /// "4 s", "3 min", "2 h 10 min"
  static String duration(Duration d) {
    if (d.isNegative) d = Duration.zero;
    if (d.inSeconds < 60) return '${d.inSeconds} s';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    if (d.inHours < 24) {
      final m = d.inMinutes % 60;
      return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
    }
    final h = d.inHours % 24;
    return h == 0 ? '${d.inDays} d' : '${d.inDays} d $h h';
  }

  /// The prototype's LEDs use milliwatts, so energy is often well under 1 Wh.
  static ({String value, String unit}) energy(double wh) {
    if (wh.abs() >= 1) return (value: wh.toStringAsFixed(2), unit: 'Wh');
    return (value: (wh * 1000).toStringAsFixed(wh.abs() * 1000 >= 10 ? 1 : 2), unit: 'mWh');
  }

  static ({String value, String unit}) power(double mw) {
    if (mw.abs() >= 1000) return (value: (mw / 1000).toStringAsFixed(2), unit: 'W');
    return (value: mw.toStringAsFixed(mw.abs() >= 100 ? 0 : 1), unit: 'mW');
  }

  static ({String value, String unit}) co2(double grams) {
    if (grams.abs() >= 1000) return (value: (grams / 1000).toStringAsFixed(2), unit: 'kg');
    if (grams.abs() >= 1) return (value: grams.toStringAsFixed(2), unit: 'g');
    return (value: (grams * 1000).toStringAsFixed(1), unit: 'mg');
  }

  static String count(int n) => NumberFormat.decimalPattern().format(n);
}
