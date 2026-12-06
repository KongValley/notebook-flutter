import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import '../state/workspace_controller.dart';
import 'turso_config_native.dart';
import 'workspace_storage.dart';

WorkspaceStorage? createWorkspaceStorage() {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
  return FileWorkspaceStorage(resolveDirectory: resolveNativeAppDataDirectory);
}

/// JSON-backed workspace persistence stored in the app's private data folder.
class FileWorkspaceStorage implements WorkspaceStorage {
  FileWorkspaceStorage({required this._resolveDirectory});

  final Future<String?> Function() _resolveDirectory;
  String? _cachedPath;
  Future<void> _ioQueue = Future<void>.value();

  Future<File?> _file() async {
    _cachedPath ??= await _resolveDirectory();
    final dir = _cachedDir;
    if (dir == null || dir.isEmpty) return null;
    return File(path.join(dir, 'mononote_workspace.json'));
  }

  String? get _cachedDir => _cachedPath;

  @override
  Future<WorkspaceState?> load() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      return WorkspaceState.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(WorkspaceState state) {
    final next = _ioQueue.catchError((Object _) {}).then((_) async {
      final file = await _file();
      if (file == null) return;
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
      await temp.rename(file.path);
    });
    _ioQueue = next;
    return next;
  }
}
