import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/network/supabase_request_guard.dart';
import '../../../core/utils/logger.dart';
import '../../../domain/entities/onboarding_data.dart';

/// Supabase data source for language options (PUBLIC catalog).
class SupabaseLanguageDataSource {
  final SupabaseClient _client;
  final SupabaseRequestGuard? _guard;

  SupabaseLanguageDataSource({
    SupabaseClient? client,
    SupabaseRequestGuard? guard,
  })  : _client = client ?? Supabase.instance.client,
        _guard = guard;

  /// Fetch all active language options, ordered by order_index.
  Future<List<LanguageOption>> getLanguageOptions() async {
    try {
      logger.d('Fetching language options from Supabase');

      final response = _guard != null
          ? await _guard.execute<dynamic>(
              policy: ApiAuthPolicy.public,
              publicOperation: (anonRest) => anonRest
                  .from('language_options')
                  .select()
                  .eq('is_active', true)
                  .order('order_index', ascending: true),
              operation: (client) => client
                  .from('language_options')
                  .select()
                  .eq('is_active', true)
                  .order('order_index', ascending: true),
            )
          : await _client
              .from('language_options')
              .select()
              .eq('is_active', true)
              .order('order_index', ascending: true);

      final options =
          (response as List)
              .map(
                (json) => LanguageOption.fromJson(json as Map<String, dynamic>),
              )
              .toList();

      logger.i('Fetched ${options.length} language options');
      return options;
    } catch (e) {
      logger.e('Error fetching language options', e);
      rethrow;
    }
  }

  /// Get a specific language option by code.
  Future<LanguageOption?> getLanguageByCode(String languageCode) async {
    try {
      final response = _guard != null
          ? await _guard.execute<Map<String, dynamic>?>(
              policy: ApiAuthPolicy.public,
              publicOperation: (anonRest) => anonRest
                  .from('language_options')
                  .select()
                  .eq('language_code', languageCode)
                  .eq('is_active', true)
                  .maybeSingle(),
              operation: (client) => client
                  .from('language_options')
                  .select()
                  .eq('language_code', languageCode)
                  .eq('is_active', true)
                  .maybeSingle(),
            )
          : await _client
              .from('language_options')
              .select()
              .eq('language_code', languageCode)
              .eq('is_active', true)
              .maybeSingle();

      if (response == null) return null;
      return LanguageOption.fromJson(response);
    } catch (e) {
      logger.e('Error fetching language by code: $languageCode', e);
      return null;
    }
  }
}
