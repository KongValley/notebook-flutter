import 'dart:math' as math;

import '../models/note_models.dart';
import '../state/workspace_controller.dart';

/// Snapshot of remote workspace state, active content hashes, and soft-delete
/// tombstones loaded from Turso.
class TursoCloudSnapshot {
  const TursoCloudSnapshot({
    required this.workspace,
    required this.noteHashes,
    required this.tombstones,
    this.nextIdCounter = 1,
  });

  final WorkspaceState? workspace;
  final Map<String, String> noteHashes;
  final Map<String, int> tombstones;
  final int nextIdCounter;

  Map<String, NoteDocument> get documents =>
      workspace?.documents ?? const <String, NoteDocument>{};

  bool get isCompletelyEmpty =>
      (workspace == null || workspace!.documents.isEmpty) && tombstones.isEmpty;
}

/// Summary metrics produced by reconciling local and remote workspace state.
class WorkspaceMergeReport {
  const WorkspaceMergeReport({
    required this.pulledCount,
    required this.pushedCount,
    required this.deletedLocallyCount,
    required this.tombstonesUploadedCount,
    required this.conflictTitles,
  });

  final int pulledCount;
  final int pushedCount;
  final int deletedLocallyCount;
  final int tombstonesUploadedCount;
  final List<String> conflictTitles;

  bool get hasConflicts => conflictTitles.isNotEmpty;
}

/// Result of a per-note three-way merge between local state and Turso state.
class WorkspaceMergeResult {
  const WorkspaceMergeResult({
    required this.mergedState,
    required this.noteIdsToUpload,
    required this.tombstonesToUpload,
    required this.confirmedCloudHashes,
    required this.workspaceMetaDirty,
    required this.report,
  });

  final WorkspaceState mergedState;
  final List<String> noteIdsToUpload;
  final Map<String, int> tombstonesToUpload;
  final Map<String, String> confirmedCloudHashes;
  final bool workspaceMetaDirty;
  final WorkspaceMergeReport report;

  bool get needsUpload =>
      noteIdsToUpload.isNotEmpty ||
      tombstonesToUpload.isNotEmpty ||
      workspaceMetaDirty;
}

/// Reconciles [local] workspace documents/tombstones with [cloud] at note
/// granularity, preserving offline edits as conflict copies and honoring
/// explicit deletion tombstones without deleting unrelated remote notes.
WorkspaceMergeResult mergeWorkspaceStates({
  required WorkspaceState local,
  required TursoCloudSnapshot cloud,
  required bool localHasUserMutated,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final nowMs = clock.millisecondsSinceEpoch;
  final localDocs = local.documents;
  final cloudDocs = cloud.documents;
  final baseHashes = local.syncedNoteHashes;
  final localDeletes = local.pendingDeletedNotes;
  final cloudDeletes = cloud.tombstones;

  final untouchedStarterLocal =
      !localHasUserMutated &&
      baseHashes.isEmpty &&
      localDeletes.isEmpty &&
      _matchesSeedWorkspace(localDocs);

  final orderedIds = <String>{
    ...cloudDocs.keys,
    ...localDocs.keys,
    ...baseHashes.keys,
    ...localDeletes.keys,
    ...cloudDeletes.keys,
  };

  final mergedDocs = <String, NoteDocument>{};
  final conflictCopies = <NoteDocument>[];
  final noteIdsToUpload = <String>{};
  final tombstonesToUpload = <String, int>{};
  final confirmedCloudHashes = <String, String>{};
  final remainingLocalDeletes = <String, int>{};

  var pulledCount = 0;
  var deletedLocallyCount = 0;
  final conflictTitles = <String>[];
  var conflictSeq = 0;

  NoteDocument buildConflictCopy(NoteDocument loser) {
    conflictSeq++;
    final reserved = <String>{
      ...mergedDocs.keys,
      ...localDocs.keys,
      ...cloudDocs.keys,
      ...localDeletes.keys,
      ...cloudDeletes.keys,
      for (final copy in conflictCopies) copy.id,
    };
    var copyId = '${loser.id}-conflict-${nowMs.toRadixString(36)}-$conflictSeq';
    while (reserved.contains(copyId)) {
      conflictSeq++;
      copyId = '${loser.id}-conflict-${nowMs.toRadixString(36)}-$conflictSeq';
    }
    final copyTitle = _formatConflictTitle(loser.title, clock);
    return loser.copyWith(
      id: copyId,
      title: copyTitle,
      badge: '冲突副本',
      childrenIds: const [],
      updatedLabel: '冲突副本 · ${_clockLabel(clock)}',
      updatedAt: nowMs + conflictSeq,
    );
  }

  for (final id in orderedIds) {
    final l = localDocs[id];
    final c = cloudDocs[id];
    final lHash = l == null ? null : stableNoteSyncHash(l);
    final cHash = c == null
        ? null
        : (cloud.noteHashes[id] ?? stableNoteSyncHash(c));
    final b = baseHashes[id];
    final lDel = localDeletes[id];
    final cDel = cloudDeletes[id];

    if (l != null && c != null) {
      if (lHash == cHash) {
        mergedDocs[id] = c.updatedAt >= l.updatedAt ? c : l;
        confirmedCloudHashes[id] = cHash!;
        continue;
      }

      if (untouchedStarterLocal) {
        mergedDocs[id] = c;
        confirmedCloudHashes[id] = cHash!;
        pulledCount++;
        continue;
      }

      late final bool localEdited;
      late final bool cloudEdited;
      if (b != null) {
        localEdited = lHash != b;
        cloudEdited = cHash != b;
      } else {
        final seedHash = seedNoteSyncHashes[id];
        final localUntouchedSeed = seedHash != null && lHash == seedHash;
        final cloudUntouchedSeed = seedHash != null && cHash == seedHash;
        localEdited = !localUntouchedSeed;
        cloudEdited = !cloudUntouchedSeed;
      }

      if (!localEdited && cloudEdited) {
        mergedDocs[id] = c;
        confirmedCloudHashes[id] = cHash!;
        pulledCount++;
      } else if (localEdited && !cloudEdited) {
        mergedDocs[id] = l;
        if (b != null) confirmedCloudHashes[id] = b;
        noteIdsToUpload.add(id);
      } else {
        final localWins = l.updatedAt != c.updatedAt
            ? l.updatedAt > c.updatedAt
            : localHasUserMutated;
        final winner = localWins ? l : c;
        final loser = localWins ? c : l;
        mergedDocs[id] = winner;
        if (localWins) {
          if (b != null) confirmedCloudHashes[id] = b;
          noteIdsToUpload.add(id);
        } else {
          confirmedCloudHashes[id] = cHash!;
          pulledCount++;
        }

        final copyDoc = buildConflictCopy(loser);
        conflictCopies.add(copyDoc);
        conflictTitles.add(copyDoc.title);
        noteIdsToUpload.add(copyDoc.id);
      }
      continue;
    }

    if (l == null && c != null) {
      if (lDel != null) {
        final cloudChangedAfterDelete =
            c.updatedAt > lDel && (b == null || cHash != b);
        if (cloudChangedAfterDelete) {
          mergedDocs[id] = c;
          confirmedCloudHashes[id] = cHash!;
          pulledCount++;
        } else {
          tombstonesToUpload[id] = lDel;
          remainingLocalDeletes[id] = lDel;
        }
      } else {
        mergedDocs[id] = c;
        confirmedCloudHashes[id] = cHash!;
        pulledCount++;
      }
      continue;
    }

    if (l != null && c == null) {
      if (cDel != null) {
        final localUntouchedSeed =
            b == null &&
            seedNoteSyncHashes[id] != null &&
            lHash == seedNoteSyncHashes[id];
        final localUntouched = (b != null && lHash == b) || localUntouchedSeed;
        if (localUntouched) {
          deletedLocallyCount++;
        } else if (l.updatedAt > cDel) {
          mergedDocs[id] = l;
          noteIdsToUpload.add(id);
        } else {
          // Local had offline edits prior to remote delete: preserve as conflict copy.
          final copyDoc = buildConflictCopy(l);
          conflictCopies.add(copyDoc);
          conflictTitles.add(copyDoc.title);
          noteIdsToUpload.add(copyDoc.id);
          deletedLocallyCount++;
        }
      } else {
        if (untouchedStarterLocal && cloudDocs.isNotEmpty) {
          deletedLocallyCount++;
        } else {
          mergedDocs[id] = l;
          noteIdsToUpload.add(id);
        }
      }
      continue;
    }

    // l == null && c == null
    if (lDel != null && cDel == null && b != null) {
      tombstonesToUpload[id] = lDel;
      remainingLocalDeletes[id] = lDel;
    }
  }

  for (final copy in conflictCopies) {
    mergedDocs[copy.id] = copy;
  }

  // Fallback safeguard: WorkspaceState always expects at least one note if both
  // cloud and local ended up empty because everything was deleted.
  if (mergedDocs.isEmpty && localDocs.isNotEmpty) {
    final fallback = localDocs.values.first;
    mergedDocs[fallback.id] = fallback;
    noteIdsToUpload.add(fallback.id);
  }

  final repaired = _repairHierarchy(
    mergedDocs,
    cloudHashes: cloud.noteHashes,
    baseHashes: baseHashes,
    alreadyUploading: noteIdsToUpload,
  );

  final cloudState = cloud.workspace;
  final rawTabs = <String>[
    if (untouchedStarterLocal && cloudState != null)
      ...cloudState.openTabs
    else
      ...local.openTabs,
    for (final copy in conflictCopies) copy.id,
  ];
  final openTabs = <String>[];
  for (final tab in rawTabs) {
    if (repaired.containsKey(tab) && !openTabs.contains(tab)) {
      openTabs.add(tab);
    }
  }
  if (openTabs.isEmpty) {
    openTabs.add(repaired.keys.first);
  }
  while (openTabs.length > 5) {
    final removeIndex = openTabs.indexWhere(
      (id) =>
          id != local.activePageId &&
          !conflictCopies.any((copy) => copy.id == id),
    );
    openTabs.removeAt(removeIndex >= 0 ? removeIndex : 0);
  }

  String activePageId;
  if (untouchedStarterLocal &&
      cloudState != null &&
      repaired.containsKey(cloudState.activePageId)) {
    activePageId = cloudState.activePageId;
  } else if (repaired.containsKey(local.activePageId)) {
    activePageId = local.activePageId;
  } else if (cloudState != null && repaired.containsKey(cloudState.activePageId)) {
    activePageId = cloudState.activePageId;
  } else {
    activePageId = openTabs.first;
  }

  final expandedSource = untouchedStarterLocal && cloudState != null
      ? cloudState.expandedTreeIds
      : local.expandedTreeIds;
  final expandedTreeIds = <String>{
    for (final id in expandedSource)
      if (repaired.containsKey(id)) id,
    for (final copy in conflictCopies)
      if (copy.parentId != null && repaired.containsKey(copy.parentId))
        copy.parentId!,
  };

  final themeMode = untouchedStarterLocal && cloudState != null
      ? cloudState.themeMode
      : local.themeMode;
  final isSidebarOpen = untouchedStarterLocal && cloudState != null
      ? cloudState.isSidebarOpen
      : local.isSidebarOpen;
  final isFloatingToolbarVisible = untouchedStarterLocal && cloudState != null
      ? cloudState.isFloatingToolbarVisible
      : local.isFloatingToolbarVisible;
  final nextIdCounter = math.max(
    local.nextIdCounter,
    math.max(cloudState?.nextIdCounter ?? 1, cloud.nextIdCounter),
  );

  final mergedState = WorkspaceState(
    documents: Map<String, NoteDocument>.unmodifiable(repaired),
    openTabs: List<String>.unmodifiable(openTabs),
    activePageId: activePageId,
    expandedTreeIds: Set<String>.unmodifiable(expandedTreeIds),
    isSidebarOpen: isSidebarOpen,
    isInspectorOpen: local.isInspectorOpen,
    isFloatingToolbarVisible: isFloatingToolbarVisible,
    themeMode: themeMode,
    nextIdCounter: nextIdCounter,
    syncedNoteHashes: Map<String, String>.unmodifiable(confirmedCloudHashes),
    pendingDeletedNotes: Map<String, int>.unmodifiable(remainingLocalDeletes),
  );

  final workspaceMetaDirty =
      cloudState == null ||
      noteIdsToUpload.isNotEmpty ||
      tombstonesToUpload.isNotEmpty;

  return WorkspaceMergeResult(
    mergedState: mergedState,
    noteIdsToUpload: List<String>.unmodifiable(noteIdsToUpload),
    tombstonesToUpload: Map<String, int>.unmodifiable(tombstonesToUpload),
    confirmedCloudHashes: Map<String, String>.unmodifiable(confirmedCloudHashes),
    workspaceMetaDirty: workspaceMetaDirty,
    report: WorkspaceMergeReport(
      pulledCount: pulledCount,
      pushedCount: noteIdsToUpload.length,
      deletedLocallyCount: deletedLocallyCount,
      tombstonesUploadedCount: tombstonesToUpload.length,
      conflictTitles: List<String>.unmodifiable(conflictTitles),
    ),
  );
}

Map<String, NoteDocument> _repairHierarchy(
  Map<String, NoteDocument> docs, {
  required Map<String, String> cloudHashes,
  required Map<String, String> baseHashes,
  required Set<String> alreadyUploading,
}) {
  final result = Map<String, NoteDocument>.from(docs);
  for (final id in result.keys.toList()) {
    final doc = result[id]!;
    final parentId = doc.parentId;
    if (parentId != null && (!result.containsKey(parentId) || parentId == id)) {
      result[id] = NoteDocument(
        id: doc.id,
        parentId: null,
        title: doc.title,
        badge: doc.badge,
        icon: doc.icon,
        iconColor: doc.iconColor,
        tags: doc.tags,
        updatedLabel: doc.updatedLabel,
        updatedAt: doc.updatedAt,
        blocks: doc.blocks,
        childrenIds: doc.childrenIds,
        isQuickLink: doc.isQuickLink,
        quickCount: doc.quickCount,
        markdownSource: doc.markdownSource,
      );
      if (cloudHashes[id] != stableNoteSyncHash(result[id]!)) {
        alreadyUploading.add(id);
      }
    }
  }

  for (final id in result.keys.toList()) {
    final doc = result[id]!;
    final expectedChildren = <String>[
      for (final childId in doc.childrenIds)
        if (result[childId]?.parentId == id) childId,
      for (final entry in result.entries)
        if (entry.value.parentId == id && !doc.childrenIds.contains(entry.key))
          entry.key,
    ];
    if (!_listEquals(doc.childrenIds, expectedChildren)) {
      final updated = doc.copyWith(childrenIds: expectedChildren);
      result[id] = updated;
      if (cloudHashes[id] != stableNoteSyncHash(updated) ||
          (baseHashes.containsKey(id) &&
              baseHashes[id] != stableNoteSyncHash(updated))) {
        alreadyUploading.add(id);
      }
    }
  }
  return result;
}

bool _matchesSeedWorkspace(Map<String, NoteDocument> docs) {
  if (docs.length != seedNoteSyncHashes.length) return false;
  for (final entry in seedNoteSyncHashes.entries) {
    final doc = docs[entry.key];
    if (doc == null || stableNoteSyncHash(doc) != entry.value) {
      return false;
    }
  }
  return true;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _clockLabel(DateTime time) {
  final hh = time.hour.toString().padLeft(2, '0');
  final mm = time.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

String _formatConflictTitle(String originalTitle, DateTime time) {
  final stripped = originalTitle.replaceFirst(
    RegExp(r'\s*\(冲突副本(?:\s+\d{2}:\d{2})?\)$'),
    '',
  );
  final base = stripped.trim().isEmpty ? originalTitle : stripped.trim();
  return '$base (冲突副本 ${_clockLabel(time)})';
}
