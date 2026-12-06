import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;

import '../models/note_models.dart';
import '../state/workspace_controller.dart';
import 'turso_client.dart';
import 'turso_config.dart';
import 'workspace_merge.dart';

/// Relational SQLite-backed workspace repository over Turso Hrana v2 HTTP.
class TursoWorkspaceRepository {
  TursoWorkspaceRepository({TursoClient? client})
    : _client = client ?? TursoClient();

  final TursoClient _client;
  String? _schemaInitializedEndpoint;
  final Map<String, String> _syncedNoteSnapshots = <String, String>{};
  Future<void> _writeQueue = Future<void>.value();

  static const List<TursoStatement> _schemaStatements = [
    TursoStatement('''
CREATE TABLE IF NOT EXISTS mononote_workspace_meta (
  id TEXT PRIMARY KEY,
  active_page_id TEXT NOT NULL,
  open_tabs_json TEXT NOT NULL,
  expanded_tree_ids_json TEXT NOT NULL,
  theme_mode TEXT NOT NULL,
  is_sidebar_open INTEGER NOT NULL DEFAULT 1,
  is_floating_toolbar_visible INTEGER NOT NULL DEFAULT 0,
  next_id_counter INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL
)'''),
    TursoStatement('''
CREATE TABLE IF NOT EXISTS mononote_notes (
  id TEXT PRIMARY KEY,
  parent_id TEXT,
  title TEXT NOT NULL,
  badge TEXT NOT NULL,
  icon TEXT NOT NULL,
  icon_color TEXT NOT NULL,
  tags_json TEXT NOT NULL,
  updated_label TEXT NOT NULL,
  children_ids_json TEXT NOT NULL,
  is_quick_link INTEGER NOT NULL DEFAULT 0,
  quick_count INTEGER,
  markdown_source_json TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL
)'''),
    TursoStatement('''
CREATE TABLE IF NOT EXISTS mononote_blocks (
  note_id TEXT NOT NULL,
  id TEXT NOT NULL,
  position INTEGER NOT NULL,
  type TEXT NOT NULL,
  content_json TEXT NOT NULL,
  checked INTEGER NOT NULL DEFAULT 0,
  heading_level INTEGER NOT NULL DEFAULT 2,
  code_info TEXT NOT NULL DEFAULT '',
  original_markdown TEXT,
  target_page_id TEXT,
  target_title TEXT,
  target_excerpt TEXT,
  target_icon TEXT,
  target_icon_color TEXT,
  PRIMARY KEY (note_id, id)
)'''),
    TursoStatement(
      'CREATE INDEX IF NOT EXISTS idx_mononote_blocks_note '
      'ON mononote_blocks(note_id, position)',
    ),
    TursoStatement('''
CREATE TABLE IF NOT EXISTS mononote_note_tombstones (
  note_id TEXT PRIMARY KEY,
  deleted_at INTEGER NOT NULL
)'''),
  ];

  bool get hasSessionBaseline =>
      _schemaInitializedEndpoint != null && _syncedNoteSnapshots.isNotEmpty;

  void resetSessionCache() {
    _schemaInitializedEndpoint = null;
    _syncedNoteSnapshots.clear();
  }

  /// Ensures tables exist and returns the current cloud document count.
  Future<int> probe(TursoConfig config) async {
    final endpoint = config.pipelineUri?.toString();
    final needSchema = _schemaInitializedEndpoint != endpoint;
    final statements = <TursoStatement>[
      if (needSchema) ..._schemaStatements,
      const TursoStatement('SELECT COUNT(*) AS note_count FROM mononote_notes'),
    ];
    final results = await _client.executePipeline(config, statements);
    _schemaInitializedEndpoint = endpoint;
    final rows = results.last.rows;
    if (rows.isEmpty) return 0;
    return (rows.first['note_count'] as num?)?.toInt() ?? 0;
  }

  /// Pulls active workspace notes along with content hashes and deletion tombstones.
  Future<TursoCloudSnapshot> loadSnapshot(TursoConfig config) async {
    final endpoint = config.pipelineUri?.toString();
    final needSchema = _schemaInitializedEndpoint != endpoint;
    final statements = <TursoStatement>[
      if (needSchema) ..._schemaStatements,
      TursoStatement(
        'SELECT * FROM mononote_workspace_meta WHERE id = ? LIMIT 1',
        [TursoArg.text('default')],
      ),
      const TursoStatement(
        'SELECT * FROM mononote_notes ORDER BY sort_order ASC',
      ),
      const TursoStatement(
        'SELECT * FROM mononote_blocks ORDER BY note_id ASC, position ASC',
      ),
      const TursoStatement(
        'SELECT note_id, deleted_at FROM mononote_note_tombstones',
      ),
    ];
    final results = await _client.executePipeline(config, statements);
    _schemaInitializedEndpoint = endpoint;
    final offset = needSchema ? _schemaStatements.length : 0;
    final metaRows = results[offset].rows;
    final noteRows = results[offset + 1].rows;
    final blockRows = results[offset + 2].rows;
    final tombstoneRows = results[offset + 3].rows;

    final tombstones = <String, int>{};
    for (final row in tombstoneRows) {
      final noteId = row['note_id'] as String?;
      if (noteId == null || noteId.isEmpty) continue;
      tombstones[noteId] = _asInt(row['deleted_at']);
    }

    if (noteRows.isEmpty) {
      _syncedNoteSnapshots.clear();
      return TursoCloudSnapshot(
        workspace: null,
        noteHashes: const {},
        tombstones: Map<String, int>.unmodifiable(tombstones),
      );
    }

    final blocksByNote = <String, List<NoteBlock>>{};
    for (final row in blockRows) {
      final noteId = row['note_id'] as String?;
      if (noteId == null || noteId.isEmpty) continue;
      final contentRaw = row['content_json'] as String? ?? '{}';
      Object? contentDecoded;
      try {
        contentDecoded = jsonDecode(contentRaw);
      } catch (_) {
        contentDecoded = null;
      }
      final blockJson = <String, Object?>{
        'id': row['id'] as String? ?? '',
        'type': row['type'] as String? ?? NoteBlockType.paragraph.name,
        if (contentDecoded is Map<String, Object?>)
          'content': contentDecoded
        else
          'text': '',
        'checked': _asInt(row['checked']) != 0,
        'headingLevel': _asInt(row['heading_level'], fallback: 2),
        'codeInfo': row['code_info'] as String? ?? '',
        if (row['original_markdown'] != null)
          'originalMarkdown': row['original_markdown'],
        if (row['target_page_id'] != null)
          'targetPageId': row['target_page_id'],
        if (row['target_title'] != null) 'targetTitle': row['target_title'],
        if (row['target_excerpt'] != null)
          'targetExcerpt': row['target_excerpt'],
        if (row['target_icon'] != null) 'targetIcon': row['target_icon'],
        if (row['target_icon_color'] != null)
          'targetIconColor': row['target_icon_color'],
      };
      final block = NoteBlock.fromJson(blockJson);
      blocksByNote.putIfAbsent(noteId, () => <NoteBlock>[]).add(block);
    }

    final docs = <String, NoteDocument>{};
    final noteHashes = <String, String>{};
    final loadedSnapshots = <String, String>{};
    var sortIndex = 0;
    for (final row in noteRows) {
      final id = row['id'] as String? ?? '';
      if (id.isEmpty) continue;
      final noteBlocks = List<NoteBlock>.unmodifiable(
        blocksByNote[id] ?? const <NoteBlock>[],
      );
      final rawSourceJson = row['markdown_source_json'] as String?;
      Object? sourceDecoded;
      if (rawSourceJson != null && rawSourceJson.isNotEmpty) {
        try {
          sourceDecoded = jsonDecode(rawSourceJson);
        } catch (_) {
          sourceDecoded = null;
        }
      }
      final docJson = <String, Object?>{
        'id': id,
        if (row['parent_id'] != null) 'parentId': row['parent_id'],
        'title': row['title'] as String? ?? '未命名笔记',
        'badge': row['badge'] as String? ?? '笔记',
        'icon': row['icon'] as String? ?? NoteIconKind.file.name,
        'iconColor': row['icon_color'] as String? ?? NoteIconColor.terracotta.name,
        'tags': _decodeStringList(row['tags_json']),
        'updatedLabel': row['updated_label'] as String? ?? '',
        'updatedAt': _asInt(row['updated_at']),
        'blocks': [for (final block in noteBlocks) block.toJson()],
        'childrenIds': _decodeStringList(row['children_ids_json']),
        'isQuickLink': _asInt(row['is_quick_link']) != 0,
        if (row['quick_count'] != null) 'quickCount': _asInt(row['quick_count']),
        if (sourceDecoded is Map<String, Object?>)
          'markdownSource': sourceDecoded,
      };
      final doc = NoteDocument.fromJson(docJson);
      docs[id] = doc;
      final contentHash = stableNoteSyncHash(doc);
      noteHashes[id] = contentHash;
      loadedSnapshots[id] = _noteSignature(sortIndex, contentHash);
      sortIndex++;
    }

    if (docs.isEmpty) {
      _syncedNoteSnapshots.clear();
      return TursoCloudSnapshot(
        workspace: null,
        noteHashes: const {},
        tombstones: Map<String, int>.unmodifiable(tombstones),
      );
    }
    _syncedNoteSnapshots
      ..clear()
      ..addAll(loadedSnapshots);

    final meta = metaRows.isEmpty ? const <String, Object?>{} : metaRows.first;
    final openTabs = [
      for (final tab in _decodeStringList(meta['open_tabs_json']))
        if (docs.containsKey(tab)) tab,
    ];
    final normalizedTabs = openTabs.isEmpty ? [docs.keys.first] : openTabs;
    final rawActive = meta['active_page_id'] as String?;
    final activePageId = rawActive != null && docs.containsKey(rawActive)
        ? rawActive
        : normalizedTabs.first;
    final expandedIds = {
      for (final id in _decodeStringList(meta['expanded_tree_ids_json']))
        if (docs.containsKey(id)) id,
    };
    final themeName = meta['theme_mode'] as String?;
    final themeMode = themeName == ThemeMode.dark.name
        ? ThemeMode.dark
        : ThemeMode.light;
    final nextIdCounter = _asInt(meta['next_id_counter'], fallback: 1);

    final workspace = WorkspaceState(
      documents: docs,
      openTabs: normalizedTabs,
      activePageId: activePageId,
      expandedTreeIds: expandedIds,
      isSidebarOpen:
          meta.isEmpty ? true : _asInt(meta['is_sidebar_open'], fallback: 1) != 0,
      isFloatingToolbarVisible:
          _asInt(meta['is_floating_toolbar_visible']) != 0,
      themeMode: themeMode,
      nextIdCounter: nextIdCounter,
      syncedNoteHashes: Map<String, String>.unmodifiable(noteHashes),
    );
    return TursoCloudSnapshot(
      workspace: workspace,
      noteHashes: Map<String, String>.unmodifiable(noteHashes),
      tombstones: Map<String, int>.unmodifiable(tombstones),
      nextIdCounter: nextIdCounter,
    );
  }

  /// Pulls the full workspace state from Turso, or `null` if the database has no notes yet.
  Future<WorkspaceState?> load(TursoConfig config) async =>
      (await loadSnapshot(config)).workspace;

  /// Atomically persists workspace metadata, dirty notes/blocks, and explicit
  /// deletion tombstones to Turso without touching unrelated remote notes.
  Future<void> save(
    TursoConfig config,
    WorkspaceState state, {
    Map<String, int> tombstones = const {},
    Set<String>? onlyNoteIds,
  }) {
    final completer = Completer<void>();
    _writeQueue = _writeQueue
        .catchError((Object _) {})
        .then((_) async {
          try {
            await _performSave(
              config,
              state,
              tombstones: tombstones,
              onlyNoteIds: onlyNoteIds,
            );
            completer.complete();
          } catch (error, stackTrace) {
            completer.completeError(error, stackTrace);
          }
        });
    return completer.future;
  }

  Future<void> _performSave(
    TursoConfig config,
    WorkspaceState state, {
    required Map<String, int> tombstones,
    required Set<String>? onlyNoteIds,
  }) async {
    final endpoint = config.pipelineUri?.toString();
    final needSchema = _schemaInitializedEndpoint != endpoint;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final statements = <TursoStatement>[
      if (needSchema) ..._schemaStatements,
      const TursoStatement('BEGIN'),
      TursoStatement(
        '''
INSERT INTO mononote_workspace_meta (
  id, active_page_id, open_tabs_json, expanded_tree_ids_json,
  theme_mode, is_sidebar_open, is_floating_toolbar_visible,
  next_id_counter, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET
  active_page_id = excluded.active_page_id,
  open_tabs_json = excluded.open_tabs_json,
  expanded_tree_ids_json = excluded.expanded_tree_ids_json,
  theme_mode = excluded.theme_mode,
  is_sidebar_open = excluded.is_sidebar_open,
  is_floating_toolbar_visible = excluded.is_floating_toolbar_visible,
  next_id_counter = excluded.next_id_counter,
  updated_at = excluded.updated_at''',
        [
          TursoArg.text('default'),
          TursoArg.text(state.activePageId),
          TursoArg.text(jsonEncode(state.openTabs)),
          TursoArg.text(jsonEncode(state.expandedTreeIds.toList())),
          TursoArg.text(state.themeMode.name),
          TursoArg.boolFlag(state.isSidebarOpen),
          TursoArg.boolFlag(state.isFloatingToolbarVisible),
          TursoArg.integer(state.nextIdCounter),
          TursoArg.integer(nowMs),
        ],
      ),
    ];

    final explicitDeletes = <String, int>{
      ...tombstones,
      ...state.pendingDeletedNotes,
    };
    for (final staleId in _syncedNoteSnapshots.keys) {
      if (!state.documents.containsKey(staleId) &&
          !explicitDeletes.containsKey(staleId)) {
        explicitDeletes[staleId] = nowMs;
      }
    }
    for (final entry in explicitDeletes.entries) {
      if (state.documents.containsKey(entry.key)) continue;
      statements.add(
        TursoStatement(
          'DELETE FROM mononote_blocks WHERE note_id = ?',
          [TursoArg.text(entry.key)],
        ),
      );
      statements.add(
        TursoStatement(
          'DELETE FROM mononote_notes WHERE id = ?',
          [TursoArg.text(entry.key)],
        ),
      );
      statements.add(
        TursoStatement(
          '''
INSERT INTO mononote_note_tombstones (note_id, deleted_at)
VALUES (?, ?)
ON CONFLICT(note_id) DO UPDATE SET
  deleted_at = CASE
    WHEN excluded.deleted_at > mononote_note_tombstones.deleted_at
      THEN excluded.deleted_at
    ELSE mononote_note_tombstones.deleted_at
  END''',
          [TursoArg.text(entry.key), TursoArg.integer(entry.value)],
        ),
      );
    }

    final nextSnapshots = Map<String, String>.from(_syncedNoteSnapshots);
    for (final deletedId in explicitDeletes.keys) {
      if (!state.documents.containsKey(deletedId)) {
        nextSnapshots.remove(deletedId);
      }
    }
    var sortOrder = 0;
    for (final doc in state.documents.values) {
      final contentHash = stableNoteSyncHash(doc);
      final signature = _noteSignature(sortOrder, contentHash);
      nextSnapshots[doc.id] = signature;
      final forceUpload = onlyNoteIds?.contains(doc.id) ?? false;
      final isDirty = forceUpload || _syncedNoteSnapshots[doc.id] != signature;
      if (isDirty) {
        final sourceJson = doc.markdownSource == null
            ? null
            : jsonEncode(
                doc.markdownSource!.toJson(
                  hasDirtyChanges: doc.hasMarkdownChanges,
                ),
              );
        final noteUpdatedAt = doc.updatedAt > 0 ? doc.updatedAt : nowMs;
        statements.add(
          TursoStatement(
            'DELETE FROM mononote_note_tombstones WHERE note_id = ?',
            [TursoArg.text(doc.id)],
          ),
        );
        statements.add(
          TursoStatement(
            '''
INSERT INTO mononote_notes (
  id, parent_id, title, badge, icon, icon_color, tags_json, updated_label,
  children_ids_json, is_quick_link, quick_count, markdown_source_json,
  sort_order, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET
  parent_id = excluded.parent_id,
  title = excluded.title,
  badge = excluded.badge,
  icon = excluded.icon,
  icon_color = excluded.icon_color,
  tags_json = excluded.tags_json,
  updated_label = excluded.updated_label,
  children_ids_json = excluded.children_ids_json,
  is_quick_link = excluded.is_quick_link,
  quick_count = excluded.quick_count,
  markdown_source_json = excluded.markdown_source_json,
  sort_order = excluded.sort_order,
  updated_at = excluded.updated_at''',
            [
              TursoArg.text(doc.id),
              TursoArg.nullableText(doc.parentId),
              TursoArg.text(doc.title),
              TursoArg.text(doc.badge),
              TursoArg.text(doc.icon.name),
              TursoArg.text(doc.iconColor.name),
              TursoArg.text(jsonEncode(doc.tags)),
              TursoArg.text(doc.updatedLabel),
              TursoArg.text(jsonEncode(doc.childrenIds)),
              TursoArg.boolFlag(doc.isQuickLink),
              TursoArg.nullableInt(doc.quickCount),
              TursoArg.nullableText(sourceJson),
              TursoArg.integer(sortOrder),
              TursoArg.integer(noteUpdatedAt),
            ],
          ),
        );
        statements.add(
          TursoStatement(
            'DELETE FROM mononote_blocks WHERE note_id = ?',
            [TursoArg.text(doc.id)],
          ),
        );
        for (var pos = 0; pos < doc.blocks.length; pos++) {
          final block = doc.blocks[pos];
          statements.add(
            TursoStatement(
              '''
INSERT INTO mononote_blocks (
  note_id, id, position, type, content_json, checked, heading_level,
  code_info, original_markdown, target_page_id, target_title,
  target_excerpt, target_icon, target_icon_color
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
              [
                TursoArg.text(doc.id),
                TursoArg.text(block.id),
                TursoArg.integer(pos),
                TursoArg.text(block.type.name),
                TursoArg.text(jsonEncode(block.content.toJson())),
                TursoArg.boolFlag(block.checked),
                TursoArg.integer(block.headingLevel),
                TursoArg.text(block.codeInfo),
                TursoArg.nullableText(block.originalMarkdown),
                TursoArg.nullableText(block.targetPageId),
                TursoArg.nullableText(block.targetTitle),
                TursoArg.nullableText(block.targetExcerpt),
                TursoArg.nullableText(block.targetIcon?.name),
                TursoArg.nullableText(block.targetIconColor?.name),
              ],
            ),
          );
        }
      }
      sortOrder++;
    }

    statements.add(const TursoStatement('COMMIT'));

    try {
      await _client.executePipeline(config, statements);
      _schemaInitializedEndpoint = endpoint;
      _syncedNoteSnapshots
        ..clear()
        ..addAll(nextSnapshots);
    } catch (_) {
      resetSessionCache();
      rethrow;
    }
  }

  String _noteSignature(int sortOrder, String contentHash) =>
      '$sortOrder:$contentHash';

  static List<String> _decodeStringList(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) return const [];
      return [
        for (final item in decoded)
          if (item is String) item,
      ];
    } catch (_) {
      return const [];
    }
  }

  static int _asInt(Object? raw, {int fallback = 0}) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw) ?? fallback;
    return fallback;
  }
}
