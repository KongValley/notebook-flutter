import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import 'android_document_channel.dart';
import 'turso_config.dart';

Future<String?> resolveNativeAppDataDirectory() async {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
  if (Platform.isAndroid) {
    return const AndroidDocumentChannel().getAppStoragePath();
  }
  if (Platform.isWindows) {
    final base =
        Platform.environment['LOCALAPPDATA'] ?? Platform.environment['APPDATA'];
    if (base != null && base.isNotEmpty) {
      return path.join(base, 'MonoNote');
    }
  }
  if (Platform.isMacOS) {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return path.join(home, 'Library', 'Application Support', 'MonoNote');
    }
  }
  if (Platform.isLinux) {
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final home = Platform.environment['HOME'];
    if (xdg != null && xdg.isNotEmpty) {
      return path.join(xdg, 'mononote');
    }
    if (home != null && home.isNotEmpty) {
      return path.join(home, '.local', 'share', 'mononote');
    }
  }
  return null;
}

TursoConfigStore? createTursoConfigStore() {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
  return FileTursoConfigStore(resolveDirectory: resolveNativeAppDataDirectory);
}

/// Persists Turso endpoint and token locally on device (never committed to source).
class FileTursoConfigStore implements TursoConfigStore {
  FileTursoConfigStore({required this._resolveDirectory});

  final Future<String?> Function() _resolveDirectory;
  String? _cachedDir;
  Future<void> _ioQueue = Future<void>.value();

  Future<File?> _file() async {
    _cachedDir ??= await _resolveDirectory();
    final dir = _cachedDir;
    if (dir == null || dir.isEmpty) return null;
    return File(path.join(dir, 'mononote_turso_config.json'));
  }

  @override
  Future<TursoConfig> load() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return const TursoConfig();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const TursoConfig();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return const TursoConfig();
      return TursoConfig.fromJson(decoded);
    } catch (_) {
      return const TursoConfig();
    }
  }

  @override
  Future<void> save(TursoConfig config) {
    final next = _ioQueue.catchError((Object _) {}).then((_) async {
      final file = await _file();
      if (file == null) return;
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(config.toJson()), flush: true);
      await temp.rename(file.path);
    });
    _ioQueue = next;
    return next;
  }

  @override
  Future<void> clear() {
    final next = _ioQueue.catchError((Object _) {}).then((_) async {
      final file = await _file();
      if (file != null && await file.exists()) {
        await file.delete();
      }
    });
    _ioQueue = next;
    return next;
  }
}
