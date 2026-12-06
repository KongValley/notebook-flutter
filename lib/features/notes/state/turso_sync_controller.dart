import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/turso_client.dart';
import '../data/turso_config.dart';
import '../data/turso_config_store.dart';
import '../data/turso_workspace_storage.dart';
import '../data/workspace_merge.dart';
import '../models/note_models.dart';
import 'workspace_controller.dart';

enum TursoSyncPhase { unconfigured, idle, syncing, synced, error }

@immutable
class TursoSyncState {
  const TursoSyncState({
    this.config = const TursoConfig(),
    this.phase = TursoSyncPhase.unconfigured,
    this.cloudNoteCount,
    this.lastSyncedAt,
    this.lastSyncSummary,
    this.lastConflictTitles = const [],
    this.errorMessage,
  });

  final TursoConfig config;
  final TursoSyncPhase phase;
  final int? cloudNoteCount;
  final DateTime? lastSyncedAt;
  final String? lastSyncSummary;
  final List<String> lastConflictTitles;
  final String? errorMessage;

  bool get isConfigured => config.isConfigured;
  bool get hasConflicts => lastConflictTitles.isNotEmpty;

  TursoSyncState copyWith({
    TursoConfig? config,
    TursoSyncPhase? phase,
    int? cloudNoteCount,
    bool clearCloudNoteCount = false,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    String? lastSyncSummary,
    bool clearLastSyncSummary = false,
    List<String>? lastConflictTitles,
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
      lastSyncSummary: clearLastSyncSummary
          ? null
          : (lastSyncSummary ?? this.lastSyncSummary),
      lastConflictTitles: lastConflictTitles ?? this.lastConflictTitles,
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
      await _reconcileAndSync(config);
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        phase: TursoSyncPhase.error,
        errorMessage: error.toString(),
      );
    }
  }

  Future<({int count, String message})> _reconcileAndSync(
    TursoConfig config, {
    bool isInitialConnect = false,
  }) async {
    final cloudSnapshot = await _repo.loadSnapshot(config);
    if (!ref.mounted) return (count: 0, message: '已同步');

    final workspaceNotifier = ref.read(workspaceProvider.notifier);
    final local = ref.read(workspaceProvider);

    if (cloudSnapshot.isCompletelyEmpty) {
      await _repo.save(
        config,
        local,
        tombstones: local.pendingDeletedNotes,
      );
      if (!ref.mounted) return (count: local.documents.length, message: '已上传');
      final syncedHashes = {
        for (final entry in local.documents.entries)
          entry.key: stableNoteSyncHash(entry.value),
      };
      workspaceNotifier.markCloudSyncBaseline(
        syncedHashes: syncedHashes,
        clearedDeletedIds: local.pendingDeletedNotes.keys,
      );
      final msg = isInitialConnect
          ? '已初始化云端表结构并上传 ${local.documents.length} 篇笔记'
          : '已上传 ${local.documents.length} 篇笔记到 Turso';
      state = state.copyWith(
        config: config,
        phase: TursoSyncPhase.synced,
        cloudNoteCount: local.documents.length,
        lastSyncedAt: DateTime.now(),
        lastSyncSummary: msg,
        lastConflictTitles: const [],
        clearErrorMessage: true,
      );
      return (count: local.documents.length, message: msg);
    }

    final merge = mergeWorkspaceStates(
      local: local,
      cloud: cloudSnapshot,
      localHasUserMutated: workspaceNotifier.hasUserMutated,
    );

    if (merge.needsUpload) {
      workspaceNotifier.applyMergedWorkspace(merge.mergedState);
      await _repo.save(
        config,
        merge.mergedState,
        tombstones: merge.tombstonesToUpload,
        onlyNoteIds: merge.noteIdsToUpload.toSet(),
      );
      if (!ref.mounted) {
        return (count: merge.mergedState.documents.length, message: '已合并');
      }
      final finalHashes = {
        for (final entry in merge.mergedState.documents.entries)
          entry.key: stableNoteSyncHash(entry.value),
      };
      workspaceNotifier.markCloudSyncBaseline(
        syncedHashes: finalHashes,
        clearedDeletedIds: {
          ...local.pendingDeletedNotes.keys,
          ...merge.tombstonesToUpload.keys,
        },
      );
    } else {
      final remainingDeletes = Map<String, int>.from(
        merge.mergedState.pendingDeletedNotes,
      );
      for (final id in local.pendingDeletedNotes.keys) {
        remainingDeletes.remove(id);
      }
      workspaceNotifier.applyMergedWorkspace(
        merge.mergedState.copyWith(
          syncedNoteHashes: merge.confirmedCloudHashes,
          pendingDeletedNotes: Map<String, int>.unmodifiable(remainingDeletes),
        ),
      );
    }

    final totalCount = merge.mergedState.documents.length;
    final msg = _formatMergeMessage(
      merge,
      totalCount: totalCount,
      isInitialConnect: isInitialConnect,
    );
    state = state.copyWith(
      config: config,
      phase: TursoSyncPhase.synced,
      cloudNoteCount: totalCount,
      lastSyncedAt: DateTime.now(),
      lastSyncSummary: msg,
      lastConflictTitles: merge.report.conflictTitles,
      clearErrorMessage: true,
    );
    return (count: totalCount, message: msg);
  }

  String _formatMergeMessage(
    WorkspaceMergeResult merge, {
    required int totalCount,
    required bool isInitialConnect,
  }) {
    final report = merge.report;
    if (report.hasConflicts) {
      return '已自动合并 $totalCount 篇笔记，并保留 ${report.conflictTitles.length} 份冲突副本：${report.conflictTitles.join("、")}';
    }
    final parts = <String>[];
    if (report.pulledCount > 0) parts.add('拉取 ${report.pulledCount} 篇');
    if (report.pushedCount > 0) parts.add('上传 ${report.pushedCount} 篇');
    if (report.deletedLocallyCount > 0) {
      parts.add('同步删除 ${report.deletedLocallyCount} 篇');
    }
    if (report.tombstonesUploadedCount > 0) {
      parts.add('清理云端 ${report.tombstonesUploadedCount} 篇');
    }
    if (parts.isEmpty) {
      return isInitialConnect
          ? '已连接 Turso 并核对 $totalCount 篇云端笔记'
          : '已与 Turso 完成核对，当前共 $totalCount 篇笔记';
    }
    return '已与 Turso 合并同步（${parts.join("，")}），共 $totalCount 篇笔记';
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
      await _repo.probe(nextConfig);
      await _store?.save(nextConfig);
      final outcome = await _reconcileAndSync(
        nextConfig,
        isInitialConnect: true,
      );
      return outcome.message;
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
      if (!_repo.hasSessionBaseline || !silentIfNotConfigured) {
        final outcome = await _reconcileAndSync(config);
        return outcome.count;
      }
      final current = ref.read(workspaceProvider);
      await _repo.save(
        config,
        current,
        tombstones: current.pendingDeletedNotes,
      );
      if (!ref.mounted) return current.documents.length;
      final savedHashes = {
        for (final entry in current.documents.entries)
          entry.key: stableNoteSyncHash(entry.value),
      };
      ref.read(workspaceProvider.notifier).markCloudSyncBaseline(
        syncedHashes: savedHashes,
        clearedDeletedIds: current.pendingDeletedNotes.keys,
      );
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
      final outcome = await _reconcileAndSync(config);
      return outcome.count;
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
