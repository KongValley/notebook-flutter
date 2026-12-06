import 'dart:convert';

import 'package:web/web.dart' as web;

import 'turso_config.dart';

TursoConfigStore? createTursoConfigStore() => WebTursoConfigStore();

/// Stores Turso credentials in browser localStorage so public Web builds ship
/// zero embedded secrets.
class WebTursoConfigStore implements TursoConfigStore {
  static const _storageKey = 'mononote.turso.config.v1';

  @override
  Future<TursoConfig> load() async {
    try {
      final raw = web.window.localStorage.getItem(_storageKey);
      if (raw == null || raw.trim().isEmpty) return const TursoConfig();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return const TursoConfig();
      return TursoConfig.fromJson(decoded);
    } catch (_) {
      return const TursoConfig();
    }
  }

  @override
  Future<void> save(TursoConfig config) async {
    try {
      web.window.localStorage.setItem(_storageKey, jsonEncode(config.toJson()));
    } catch (_) {}
  }

  @override
  Future<void> clear() async {
    try {
      web.window.localStorage.removeItem(_storageKey);
    } catch (_) {}
  }
}
