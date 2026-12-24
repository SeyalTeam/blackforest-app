import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:blackforest_app/app_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_config.dart';

class GeoSettingsManager {
  static Map<String, dynamic>? _memoryCache;
  static DateTime? _memoryFetchedAt;
  static const String _storageKey = 'cached_branch_geo_settings';
  static const String _storageTsKey = 'cached_branch_geo_settings_ts';
  static const Duration _cacheMaxAge = Duration(minutes: 15);

  /// Returns cached settings from RAM/Disk when fresh (< 15 min),
  /// and automatically refreshes from network when stale or forced.
  static Future<Map<String, dynamic>> getSettings({
    bool forceRefresh = false,
    String? token,
  }) async {
    final now = DateTime.now();
    // 1. If RAM cache is fresh and not forcing refresh, return immediately (0 ms)
    if (!forceRefresh &&
        _memoryCache != null &&
        _memoryCache!.isNotEmpty &&
        _memoryFetchedAt != null &&
        now.difference(_memoryFetchedAt!) < _cacheMaxAge) {
      return _memoryCache!;
    }

    // 2. Check persistent disk cache if timestamp is fresh (< 15 min)
    if (!forceRefresh) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_storageKey);
        final tsMs = prefs.getInt(_storageTsKey) ?? 0;
        final isFresh =
            tsMs > 0 &&
            now.difference(DateTime.fromMillisecondsSinceEpoch(tsMs)) <
                _cacheMaxAge;
        if (raw != null && raw.isNotEmpty && isFresh) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic> && decoded.isNotEmpty) {
            _memoryCache = decoded;
            _memoryFetchedAt = DateTime.fromMillisecondsSinceEpoch(tsMs);
            return decoded;
          }
        }
      } catch (e) {
        debugPrint('GeoSettingsManager: Error reading disk cache: $e');
      }
    }

    // 3. Fetch from network when forced, empty, or cache expired
    try {
      final prefs = await SharedPreferences.getInstance();
      final effectiveToken = token ?? prefs.getString('token');
      final headers = ApiConfig.getHeaders(effectiveToken);

      final response = await http
          .get(
            Uri.parse('${ApiConfig.baseUrl}/globals/branch-geo-settings'),
            headers: {
              ...headers,
              http.skipUnauthorizedLogoutHeaderName: 'true',
            },
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          _memoryCache = decoded;
          _memoryFetchedAt = now;
          await prefs.setString(_storageKey, response.body);
          await prefs.setInt(_storageTsKey, now.millisecondsSinceEpoch);
          return decoded;
        }
      } else {
        debugPrint('GeoSettingsManager: Server returned ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('GeoSettingsManager: Network fetch failed: $e');
    }

    // 4. If network failed, fall back to whatever we have in memory or disk
    if (_memoryCache != null) return _memoryCache!;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _memoryCache = decoded;
          return decoded;
        }
      }
    } catch (_) {}

    return const <String, dynamic>{};
  }

  /// Get list of branch locations from settings
  static Future<List<dynamic>> getLocations({bool forceRefresh = false}) async {
    final settings = await getSettings(forceRefresh: forceRefresh);
    final locations = settings['locations'];
    if (locations is List) return locations;
    return const [];
  }

  /// Invalidate cache on manual user pull-to-refresh
  static void invalidateCache() {
    _memoryCache = null;
  }
}
