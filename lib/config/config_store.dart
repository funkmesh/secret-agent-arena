// Persists AppConfig (providers + role assignments + API keys) locally.
//
// On web this is browser localStorage; on mobile/desktop it's the platform
// preference store. Keys live only here on the user's device — never in git.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'provider_config.dart';

class ConfigStore {
  static const _key = 'codenames_ai.config.v1';

  Future<AppConfig> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return AppConfig.defaults();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return AppConfig.fromJson(json);
    } catch (_) {
      return AppConfig.defaults();
    }
  }

  Future<void> save(AppConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(config.toJson()));
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
