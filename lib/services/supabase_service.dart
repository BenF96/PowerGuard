import 'dart:async';
import 'dart:developer' as developer;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/channel_history_entry.dart';
import '../models/channel_monthly_energy.dart';
import '../models/channel_reading.dart';
import '../models/daily_energy.dart';
import '../models/device.dart';
import '../models/off_log.dart';
import '../models/off_schedule.dart';
import '../utils/error_mapper.dart';

/// Thin wrapper around the Supabase client: realtime streams for the admin
/// app's read-only views, and mutation methods for the writes an admin is
/// allowed to make (off commands, schedule CRUD, auth).
class SupabaseService {
  SupabaseService(this._client);

  final SupabaseClient _client;

  SupabaseClient get client => _client;

  // ---------------------------------------------------------------------
  // Auth
  // ---------------------------------------------------------------------

  Stream<AuthState> get authStateChanges => _client.auth.onAuthStateChange;

  User? get currentUser => _client.auth.currentUser;

  bool get isAuthenticated => _client.auth.currentSession != null;

  Future<void> signIn({required String email, required String password}) async {
    try {
      await _client.auth.signInWithPassword(email: email, password: password);
    } catch (e, stack) {
      developer.log('SignIn failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } catch (e, stack) {
      developer.log('SignOut failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
    }
  }

  // ---------------------------------------------------------------------
  // Realtime reads
  // ---------------------------------------------------------------------

  /// Single-device app for now: callers take the first row.
  Stream<List<Device>> devicesStream() {
    return _client
        .from('devices')
        .stream(primaryKey: ['id'])
        .handleError((e) => developer.log('devicesStream error: ${ErrorMapper.map(e)}', error: e))
        .map((rows) => rows.map(Device.fromMap).toList());
  }

  Stream<List<ChannelReading>> channelsStream() {
    return _client
        .from('channels')
        .stream(primaryKey: ['id'])
        .order('channel_number')
        .handleError((e) => developer.log('channelsStream error: ${ErrorMapper.map(e)}', error: e))
        .map((rows) => rows.map(ChannelReading.fromMap).toList());
  }

  /// Live trend for one channel, newest-first from the DB then reversed so
  /// callers get it oldest-first (chart order). Single-device app for now,
  /// same assumption channelsStream()/off_logs already make -- and realtime
  /// postgres_changes filters only support one column anyway, so this can't
  /// also filter by device_id.
  Stream<List<ChannelHistoryEntry>> channelHistoryStream(
    int channelNumber, {
    int limit = 100,
  }) {
    return _client
        .from('channel_history')
        .stream(primaryKey: ['id'])
        .eq('channel_number', channelNumber)
        .order('recorded_at', ascending: false)
        .limit(limit)
        .handleError((e) =>
            developer.log('channelHistoryStream error: ${ErrorMapper.map(e)}', error: e))
        .map((rows) => rows.reversed.map(ChannelHistoryEntry.fromMap).toList());
  }

  /// One-off lookup of the earliest `energy` reading recorded so far this
  /// calendar month (UTC), i.e. the baseline `energy` was at when the month
  /// started. Callers combine this with the latest live reading from
  /// [channelHistoryStream] to get a live-updating monthly total (`energy`
  /// is the PZEM's own cumulative kWh register) without re-querying on
  /// every tick. Returns null if there's no reading yet this month.
  Future<double?> monthStartEnergy(int channelNumber) async {
    final now = DateTime.now().toUtc();
    final monthStart = DateTime.utc(now.year, now.month, 1);
    try {
      final row = await _client
          .from('channel_history')
          .select('energy')
          .eq('channel_number', channelNumber)
          .gte('recorded_at', monthStart.toIso8601String())
          // Skip rows recorded while the meter wasn't answering (energy and
          // voltage both 0): as a baseline they'd make the whole register
          // value look like this month's consumption.
          .or('voltage.gt.0,energy.gt.0')
          .order('recorded_at')
          .limit(1)
          .maybeSingle();
      if (row == null) return null;
      return (row['energy'] as num).toDouble();
    } catch (e, stack) {
      developer.log('monthStartEnergy failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      return null;
    }
  }

  /// Per-day consumption for the last [days] local days (today included,
  /// newest first), computed server-side by the `channel_daily_energy` RPC
  /// from channel_history's first/last `energy` reading of each day. Day
  /// boundaries follow this device's current UTC offset. Limited to
  /// channel_history's 3-month retention window.
  Future<List<DailyEnergy>> dailyEnergy(int channelNumber, {int days = 7}) async {
    try {
      final rows = await _client.rpc('channel_daily_energy', params: {
        'p_channel_number': channelNumber,
        'p_days': days,
        'p_utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
      }) as List<dynamic>;
      return rows
          .map((r) => DailyEnergy.fromMap(r as Map<String, dynamic>))
          .toList();
    } catch (e, stack) {
      developer.log('dailyEnergy failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  /// Per-hour consumption (hours 0-23, oldest first) of one local [day],
  /// computed server-side by the `channel_hourly_energy` RPC. Hours add up
  /// to that day's [dailyEnergy] total. Limited to channel_history's
  /// 3-month retention window.
  Future<List<HourlyEnergy>> hourlyEnergy(int channelNumber, DateTime day) async {
    final date = DateTime(day.year, day.month, day.day);
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    try {
      final rows = await _client.rpc('channel_hourly_energy', params: {
        'p_channel_number': channelNumber,
        'p_day': '$y-$m-$d',
        // That day's own offset, in case it differs from today's (DST).
        'p_utc_offset_minutes': date.timeZoneOffset.inMinutes,
      }) as List<dynamic>;
      return rows
          .map((r) => HourlyEnergy.fromMap(r as Map<String, dynamic>))
          .toList();
    } catch (e, stack) {
      developer.log('hourlyEnergy failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  /// Past months' consumption, archived by the `archive-monthly-energy` cron
  /// job (see supabase/migrations) once each month completes -- unlike
  /// [channelHistoryStream], this survives channel_history's 3-month
  /// retention pruning, so it's the source for anything beyond the current
  /// month.
  Stream<List<ChannelMonthlyEnergy>> monthlyEnergyStream(
    int channelNumber, {
    int limit = 12,
  }) {
    return _client
        .from('channel_monthly_energy')
        .stream(primaryKey: ['id'])
        .eq('channel_number', channelNumber)
        .order('month', ascending: false)
        .limit(limit)
        .handleError((e) =>
            developer.log('monthlyEnergyStream error: ${ErrorMapper.map(e)}', error: e))
        .map((rows) => rows.map(ChannelMonthlyEnergy.fromMap).toList());
  }

  Stream<List<OffSchedule>> schedulesStream() {
    return _client
        .from('off_schedules')
        .stream(primaryKey: ['id'])
        .order('channel')
        .handleError((e) => developer.log('schedulesStream error: ${ErrorMapper.map(e)}', error: e))
        .map((rows) => rows.map(OffSchedule.fromMap).toList());
  }

  Stream<List<OffLog>> offLogsStream() {
    return _client
        .from('off_logs')
        .stream(primaryKey: ['id'])
        .order('timestamp', ascending: false)
        .limit(200)
        .handleError((e) => developer.log('offLogsStream error: ${ErrorMapper.map(e)}', error: e))
        .map((rows) => rows.map(OffLog.fromMap).toList());
  }

  // ---------------------------------------------------------------------
  // Mutations
  // ---------------------------------------------------------------------

  Future<void> sendOffCommand({
    required String deviceId,
    required int channel,
  }) async {
    try {
      await _client.from('off_commands').insert({
        'device_id': deviceId,
        'channel': channel,
        'command': 'OFF',
        'requested_by': currentUser?.id,
      });
    } catch (e, stack) {
      developer.log('sendOffCommand failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  /// Sets the overcurrent trip threshold. The firmware picks it up on its
  /// next schedule refresh (kScheduleRefreshMs, 10s).
  Future<void> updateCurrentLimit({
    required String deviceId,
    required double amps,
  }) async {
    try {
      await _client
          .from('devices')
          .update({'current_limit_a': amps}).eq('id', deviceId);
    } catch (e, stack) {
      developer.log('updateCurrentLimit failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  Future<void> createSchedule({
    required String deviceId,
    required int channel,
    required List<String> days,
    required String offTime,
    required bool enabled,
  }) async {
    try {
      await _client.from('off_schedules').insert({
        'device_id': deviceId,
        'channel': channel,
        'days': days,
        'off_time': offTime,
        'enabled': enabled,
      });
    } catch (e, stack) {
      developer.log('createSchedule failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  Future<void> updateSchedule({
    required String id,
    List<String>? days,
    String? offTime,
    bool? enabled,
  }) async {
    try {
      final updates = <String, dynamic>{};
      if (days != null) updates['days'] = days;
      if (offTime != null) updates['off_time'] = offTime;
      if (enabled != null) updates['enabled'] = enabled;
      if (updates.isEmpty) return;
      await _client.from('off_schedules').update(updates).eq('id', id);
    } catch (e, stack) {
      developer.log('updateSchedule failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }

  Future<void> deleteSchedule(String id) async {
    try {
      await _client.from('off_schedules').delete().eq('id', id);
    } catch (e, stack) {
      developer.log('deleteSchedule failed: ${ErrorMapper.map(e)}', error: e, stackTrace: stack);
      rethrow;
    }
  }
}
