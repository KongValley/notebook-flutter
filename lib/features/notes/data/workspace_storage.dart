import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/workspace_controller.dart';
import 'workspace_storage_native.dart'
    if (dart.library.js_interop) 'workspace_storage_web.dart'
    as platform;

/// Persists workspace notes locally on mobile platforms where closing the app
/// should retain edits automatically.
abstract class WorkspaceStorage {
  Future<WorkspaceState?> load();
  Future<void> save(WorkspaceState state);
}

final workspaceStorageProvider = Provider<WorkspaceStorage?>((ref) {
  return platform.createWorkspaceStorage();
});
