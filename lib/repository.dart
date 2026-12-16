import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';

/// Everything the app reads from Supabase for one pole.
class TelemetryRepository {
  TelemetryRepository(this._db, this.deviceId);

  final SupabaseClient _db;
  final String deviceId;

  Future<DeviceInfo?> device() async {
    final row = await _db.from('devices').select().eq('id', deviceId).maybeSingle();
    return row == null ? null : DeviceInfo.fromJson(row);
  }

  /// The newest reading, pushed again every time the ESP32 uploads.
  Stream<Reading?> latest() => _db
      .from('readings')
      .stream(primaryKey: ['id'])
      .eq('device_id', deviceId)
      .order('created_at', ascending: false)
      .limit(1)
      .map((rows) => rows.isEmpty ? null : Reading.fromJson(rows.first));

  Stream<List<DeviceEvent>> events({int limit = 200}) => _db
      .from('events')
      .stream(primaryKey: ['id'])
      .eq('device_id', deviceId)
      .order('created_at', ascending: false)
      .limit(limit)
      .map((rows) => rows.map(DeviceEvent.fromJson).toList());

  /// Daily use per lamp, oldest first.
  Future<List<LampDay>> lampDays({int days = 180}) async {
    final since = DateTime.now().subtract(Duration(days: days));
    final rows = await _db
        .from('lamp_daily')
        .select()
        .eq('device_id', deviceId)
        .gte('day', since.toIso8601String().substring(0, 10))
        .order('day')
        .limit(days * 4 + 8);
    return rows.map(LampDay.fromJson).toList();
  }

  /// Readings averaged into about 120 points across [hours].
  Future<List<HistoryPoint>> history(int hours) async {
    final rows = await _db.rpc<List<dynamic>>(
      'reading_history',
      params: {'p_device_id': deviceId, 'p_hours': hours},
    );
    return rows.map((r) => HistoryPoint.fromJson(Map<String, dynamic>.from(r as Map))).toList();
  }
}
