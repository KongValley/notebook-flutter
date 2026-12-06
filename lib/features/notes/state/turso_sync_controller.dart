import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/turso_client.dart';
import '../data/turso_config.dart';
import '../data/turso_config_store.dart';
import '../data/turso_workspace_storage.dart';
import 'workspace_controller.dart';

enum TursoSyncPhase { unconfigured, idle, syncing, synced, error }

@immutable
class TursoSyncState {
  const TursoSyncState({
    this.config = const TursoConfig(),
    this.phase = TursoSyncPhase.unconfigured,
    this.cloudNoteCount,
    this.lastSyncedAt,
    this.errorMessage,
  });

  final TursoConfig config;
  final TursoSyncPhase phase;
  final int? cloudNoteCount;
  final DateTime? lastSyncedAt;
  final String? errorMessage;

  bool get isConfigured => config.isConfigured;

  TursoSyncState copyWith({
    TursoConfig? config,
    TursoSyncPhase? phase,
    int? cloudNoteCount,
    bool clearCloudNoteCount = false,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return TursoSyncState(
      config: config ?? this.config,
      phase: phase ?? this.phase,
      cloudNoteCount: clearCloudNoteCount
          ? null
          : (cloudNoteCount ?? this.cloudNoteCount),
      lastSyncedAt: clearLastSyncedAt
          ? null
          : (lastSyncedAt ?? this.lastSyncedAt),
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
    );
  }
}

final tursoConfigStoreProvider = Provider<TursoConfigStore?>((ref) {
  return createPlatformTursoConfigStore();
});

final tursoClientProvider = Provider<TursoClient>((ref) {
  final client = TursoClient();
  ref.onDispose(client.close);
  return client;
});

final tursoSyncProvider = NotifierProvider<TursoSyncController, TursoSyncState>(
  TursoSyncController.new,
);

/// Coordinates local credentials, background uploads, and manual pull/push
/// synchronization against Turso / libSQL.
class TursoSyncController extends Notifier<TursoSyncState> {
  TursoConfigStore? _store;
  late TursoWorkspaceRepository _repo;
  Timer? _uploadTimer;
  bool _pendingUpload = false;

  @override
  TursoSyncState build() {
    _store = ref.watch(tursoConfigStoreProvider);
    _repo = TursoWorkspaceRepository(client: ref.watch(tursoClientProvider));
    _pendingUpload = false;
    ref.onDispose(() {
      _uploadTimer?.cancel();
    });
    unawaited(_bootstrap());
    return const TursoSyncState();
  }

  Future<void> _bootstrap() async {
    final loaded = _store != null
        ? await _store!.load()
        : const TursoConfig();
    if (!ref.mounted) return;
    if (!loaded.isConfigured) {
      state = TursoSyncState(
        config: loaded,
        phase: TursoSyncPhase.unconfigured,
      );
      return;
    }
    state = TursoSyncState(config: loaded, phase: TursoSyncPhase.idle);
    if (loaded.autoSync) {
      await _syncOnStartup(loaded);
    }
  }

  Future<void> _syncOnStartup(TursoConfig config) async {
    state = state.copyWith(
      phase: TursoSyncPhase.syncing,
      clearErrorMessage: true,
    );
    try {
      final cloud = await _repo.load(config);
      if (!ref.mounted) return;
      if (cloud != null) {
        ref.read(workspaceProvider.notifier).applySyncedWorkspace(cloud);
        state = state.copyWith(
          phase: TursoSyncPhase.synced,
          cloudNoteCount: cloud.documents.length,
          lastSyncedAt: DateTime.now(),
          clearErrorMessage: true,
        );
      } else {
        final local = ref.read(workspaceProvider);
        await _repo.save(config, local);
        if (!ref.mounted) return;
        state = state.copyWith(
          phase: TursoSyncPhase.synced,
          cloudNoteCount: local.documents.length,
          lastSyncedAt: DateTime.now(),
          clearErrorMessage: true,
        );
      }
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        phase: TursoSyncPhase.error,
        errorMessage: error.toString(),
      );
    }
  }

  void scheduleUpload() {
    if (!state.config.isConfigured || !state.config.autoSync) return;
    _pendingUpload = true;
    _uploadTimer?.cancel();
    _uploadTimer = Timer(const Duration(milliseconds: 800), () {
      _pendingUpload = false;
      unawaited(pushNow(silentIfNotConfigured: true));
    });
  }

  Future<void> flushUpload() async {
    if (!_pendingUpload || !state.config.isConfigured) return;
    _uploadTimer?.cancel();
    _pendingUpload = false;
    await pushNow(silentIfNotConfigured: true);
  }

  /// Validates [url] & [token], persists locally, ensures schema, and syncs.
  Future<String> connectAndSync({
    required String url,
    required String token,
    required bool autoSync,
  }) async {
    final nextConfig = TursoConfig(
      url: url.trim(),
      token: token.trim(),
      autoSync: autoSync,
    );
    if (!nextConfig.isConfigured) {
      throw const TursoException('请输入有效的 Turso 地址（libsql:// 或 https://）与 Auth Token。');
    }

    _repo.resetSessionCache();
    state = state.copyWith(
      config: nextConfig,
      phase: TursoSyncPhase.syncing,
      clearErrorMessage: true,
    );

    try {
      final count = await _repo.probe(nextConfig);
      await _store?.save(nextConfig);
      if (count == 0) {
        final local = ref.read(workspaceProvider);
        await _repo.save(nextConfig, local);
        if (!ref.mounted) return '已连接并上传';
        state = state.copyWith(
          config: nextConfig,
          phase: TursoSyncPhase.synced,
          cloudNoteCount: local.documents.length,
          lastSyncedAt: DateTime.now(),
          clearErrorMessage: true,
        );
        return '已初始化云端表结构并上传 ${local.documents.length} 篇笔记';
      } else {
        final cloud = await _repo.load(nextConfig);
        if (!ref.mounted) return '已同步';
        if (cloud != null) {
          ref
              .read(workspaceProvider.notifier)
              .applySyncedWorkspace(cloud, force: true);
        }
        state = state.copyWith(
          config: nextConfig,
          phase: TursoSyncPhase.synced,
          cloudNoteCount: cloud?.documents.length ?? count,
          lastSyncedAt: DateTime.now(),
          clearErrorMessage: true,
        );
        return '已连接 Turso 并拉取 ${cloud?.documents.length ?? count} 篇云端笔记';
      }
    } catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          phase: TursoSyncPhase.error,
          errorMessage: error.toString(),
        );
      }
      rethrow;
    }
  }

  Future<int> pushNow({bool silentIfNotConfigured = false}) async {
    final config = state.config;
    if (!config.isConfigured) {
      if (silentIfNotConfigured) return 0;
      throw const TursoException('尚未配置 Turso Auth Token。');
    }
    state = state.copyWith(
      phase: TursoSyncPhase.syncing,
      clearErrorMessage: true,
    );
    try {
      final current = ref.read(workspaceProvider);
      await _repo.save(config, current);
      if (!ref.mounted) return current.documents.length;
      state = state.copyWith(
        phase: TursoSyncPhase.synced,
        cloudNoteCount: current.documents.length,
        lastSyncedAt: DateTime.now(),
        clearErrorMessage: true,
      );
      return current.documents.length;
    } catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          phase: TursoSyncPhase.error,
          errorMessage: error.toString(),
        );
      }
      if (silentIfNotConfigured) return 0;
      rethrow;
    }
  }

  Future<int?> pullNow() async {
    final config = state.config;
    if (!config.isConfigured) {
      throw const TursoException('尚未配置 Turso Auth Token。');
    }
    state = state.copyWith(
      phase: TursoSyncPhase.syncing,
      clearErrorMessage: true,
    );
    try {
      final cloud = await _repo.load(config);
      if (!ref.mounted) return cloud?.documents.length;
      if (cloud == null) {
        state = state.copyWith(
          phase: TursoSyncPhase.synced,
          cloudNoteCount: 0,
          lastSyncedAt: DateTime.now(),
          clearErrorMessage: true,
        );
        return 0;
      }
      ref
          .read(workspaceProvider.notifier)
          .applySyncedWorkspace(cloud, force: true);
      state = state.copyWith(
        phase: TursoSyncPhase.synced,
        cloudNoteCount: cloud.documents.length,
        lastSyncedAt: DateTime.now(),
        clearErrorMessage: true,
      );
      return cloud.documents.length;
    } catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          phase: TursoSyncPhase.error,
          errorMessage: error.toString(),
        );
      }
      rethrow;
    }
  }

  Future<void> disconnect() async {
    _uploadTimer?.cancel();
    _pendingUpload = false;
    _repo.resetSessionCache();
    await _store?.clear();
    if (!ref.mounted) return;
    state = const TursoSyncState(
      config: TursoConfig(url: TursoConfig.defaultUrl, token: ''),
      phase: TursoSyncPhase.unconfigured,
    );
  }
}
