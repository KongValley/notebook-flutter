import 'dart:convert';

import 'package:web/web.dart' as web;

import '../state/workspace_controller.dart';
import 'workspace_storage.dart';

WorkspaceStorage? createWorkspaceStorage() => WebLocalWorkspaceStorage();

/// Persists workspace state in browser localStorage for instant reloads and
/// offline cache alongside Turso cloud sync.
class WebLocalWorkspaceStorage implements WorkspaceStorage {
  static const _storageKey = 'mononote.workspace.v1';

  @override
  Future<WorkspaceState?> load() async {
    try {
      final raw = web.window.localStorage.getItem(_storageKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      return WorkspaceState.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(WorkspaceState state) async {
    try {
      web.window.localStorage.setItem(_storageKey, jsonEncode(state.toJson()));
    } catch (_) {}
  }
}
