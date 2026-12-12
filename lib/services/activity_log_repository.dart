import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/activity_log.dart';

/// Reads the Activity Logs / audit trail. Only a trusted, active
/// Administrator can read them; the server enforces this
/// (public.search_activity_logs) and logs can never be edited or deleted.
class ActivityLogRepository {
  ActivityLogRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _supabase => _client ?? Supabase.instance.client;

  Future<ActivityLogPage> search(ActivityLogQuery query) async {
    final rows = await _supabase
        .rpc<dynamic>('search_activity_logs', params: query.toRpcParams())
        .timeout(const Duration(seconds: 20));
    if (rows is! List) return ActivityLogPage.empty;
    return ActivityLogPage.fromRows(rows);
  }
}
