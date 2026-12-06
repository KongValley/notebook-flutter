import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../data/markdown_codec.dart';
import '../data/workspace_storage.dart';
import '../models/note_models.dart';
import '../models/note_text.dart';
import 'turso_sync_controller.dart';

/// Immutable UI and document workspace state for MonoNote.
@immutable
class WorkspaceState {
  const WorkspaceState({
    required this.documents,
    required this.openTabs,
    required this.activePageId,
    required this.expandedTreeIds,
    this.isSidebarOpen = true,
    this.isInspectorOpen = false,
    this.isFloatingToolbarVisible = false,
    this.themeMode = ThemeMode.light,
    this.nextIdCounter = 1,
  });

  final Map<String, NoteDocument> documents;
  final List<String> openTabs;
  final String activePageId;
  final Set<String> expandedTreeIds;
  final bool isSidebarOpen;
  final bool isInspectorOpen;
  final bool isFloatingToolbarVisible;
  final ThemeMode themeMode;
  final int nextIdCounter;

  NoteDocument get activeDocument =>
      documents[activePageId] ?? documents.values.first;

  List<NoteDocument> get quickLinkDocuments =>
      documents.values.where((d) => d.isQuickLink).toList();

  List<NoteDocument> get rootTreeDocuments => documents.values
      .where((d) => !d.isQuickLink && d.parentId == null)
      .toList();

  List<String> get allTags {
    final seen = <String>{};
    for (final doc in documents.values) {
      seen.addAll(doc.tags);
    }
    return seen.toList();
  }

  WorkspaceState copyWith({
    Map<String, NoteDocument>? documents,
    List<String>? openTabs,
    String? activePageId,
    Set<String>? expandedTreeIds,
    bool? isSidebarOpen,
    bool? isInspectorOpen,
    bool? isFloatingToolbarVisible,
    ThemeMode? themeMode,
    int? nextIdCounter,
  }) {
    return WorkspaceState(
      documents: documents ?? this.documents,
      openTabs: openTabs ?? this.openTabs,
      activePageId: activePageId ?? this.activePageId,
      expandedTreeIds: expandedTreeIds ?? this.expandedTreeIds,
      isSidebarOpen: isSidebarOpen ?? this.isSidebarOpen,
      isInspectorOpen: isInspectorOpen ?? this.isInspectorOpen,
      isFloatingToolbarVisible:
          isFloatingToolbarVisible ?? this.isFloatingToolbarVisible,
      themeMode: themeMode ?? this.themeMode,
      nextIdCounter: nextIdCounter ?? this.nextIdCounter,
    );
  }

  Map<String, Object?> toJson() => {
    'documents': [for (final doc in documents.values) doc.toJson()],
    'openTabs': openTabs,
    'activePageId': activePageId,
    'expandedTreeIds': expandedTreeIds.toList(),
    'isSidebarOpen': isSidebarOpen,
    'isFloatingToolbarVisible': isFloatingToolbarVisible,
    'themeMode': themeMode.name,
    'nextIdCounter': nextIdCounter,
  };

  static WorkspaceState? fromJson(Map<String, Object?> json) {
    final rawDocs = json['documents'] as List<Object?>?;
    if (rawDocs == null || rawDocs.isEmpty) return null;
    final docs = <String, NoteDocument>{};
    for (final item in rawDocs.whereType<Map<String, Object?>>()) {
      final doc = NoteDocument.fromJson(item);
      if (doc.id.isNotEmpty) {
        docs[doc.id] = doc;
      }
    }
    if (docs.isEmpty) return null;

    final rawTabs = [
      for (final tab in (json['openTabs'] as List<Object?>? ?? const []))
        if (tab is String && docs.containsKey(tab)) tab,
    ];
    final openTabs = rawTabs.isEmpty ? [docs.keys.first] : rawTabs;
    final rawActive = json['activePageId'] as String?;
    final activePageId = rawActive != null && docs.containsKey(rawActive)
        ? rawActive
        : openTabs.first;
    final expandedTreeIds = {
      for (final id in (json['expandedTreeIds'] as List<Object?>? ?? const []))
        if (id is String && docs.containsKey(id)) id,
    };
    final themeName = json['themeMode'] as String?;
    final themeMode = themeName == ThemeMode.dark.name
        ? ThemeMode.dark
        : ThemeMode.light;
    return WorkspaceState(
      documents: docs,
      openTabs: openTabs,
      activePageId: activePageId,
      expandedTreeIds: expandedTreeIds,
      isSidebarOpen: json['isSidebarOpen'] as bool? ?? true,
      isFloatingToolbarVisible:
          json['isFloatingToolbarVisible'] as bool? ?? false,
      themeMode: themeMode,
      nextIdCounter: json['nextIdCounter'] as int? ?? 1,
    );
  }
}

/// Manages document tabs, hierarchical tree state, theme, and block edits.
class WorkspaceController extends Notifier<WorkspaceState> {
  Timer? _saveTimer;
  WorkspaceStorage? _storage;
  bool _hasPendingSave = false;
  bool _hasUserMutated = false;

  @override
  WorkspaceState build() {
    _storage = ref.watch(workspaceStorageProvider);
    _hasPendingSave = false;
    _hasUserMutated = false;
    ref.onDispose(() {
      _saveTimer?.cancel();
    });
    if (_storage case final storage?) {
      unawaited(_hydrate(storage));
    }
    return WorkspaceState(
      documents: seedMonoNoteDocuments(),
      openTabs: const ['vision', 'tokens'],
      activePageId: 'vision',
      expandedTreeIds: const {'vision'},
    );
  }

  Future<void> _hydrate(WorkspaceStorage storage) async {
    final loaded = await storage.load();
    if (loaded == null || _hasUserMutated) return;
    if (!ref.mounted) return;
    state = loaded;
  }

  bool applySyncedWorkspace(WorkspaceState cloudState, {bool force = false}) {
    if (!force && _hasUserMutated) return false;
    state = cloudState;
    if (_storage case final storage?) {
      unawaited(storage.save(cloudState));
    }
    return true;
  }

  void _commitState(WorkspaceState next, {bool fromUser = true}) {
    if (fromUser) _hasUserMutated = true;
    state = next;
    _scheduleSave();
  }

  void _scheduleSave() {
    ref.read(tursoSyncProvider.notifier).scheduleUpload();
    final storage = _storage;
    if (storage == null) return;
    _hasPendingSave = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), () {
      _hasPendingSave = false;
      unawaited(storage.save(state));
    });
  }

  Future<void> flushSave() async {
    final storage = _storage;
    if (storage != null && _hasPendingSave) {
      _saveTimer?.cancel();
      _hasPendingSave = false;
      await storage.save(state);
    }
    await ref.read(tursoSyncProvider.notifier).flushUpload();
  }

  void openPage(String pageId) {
    if (!state.documents.containsKey(pageId)) return;
    final tabs = List<String>.from(state.openTabs);
    if (!tabs.contains(pageId)) {
      if (tabs.length >= 5) {
        tabs.removeLast();
      }
      tabs.add(pageId);
    }
    _commitState(state.copyWith(openTabs: tabs, activePageId: pageId));
  }

  void closeTab(String pageId) {
    if (state.openTabs.length <= 1) return;
    final tabs = state.openTabs.where((id) => id != pageId).toList();
    final nextActive = state.activePageId == pageId
        ? tabs.first
        : state.activePageId;
    _commitState(state.copyWith(openTabs: tabs, activePageId: nextActive));
  }

  void cycleTab(int step) {
    final tabs = state.openTabs;
    if (tabs.length < 2) return;
    final current = tabs.indexOf(state.activePageId);
    openPage(tabs[(current + step) % tabs.length]);
  }

  void toggleSidebar() {
    _commitState(state.copyWith(isSidebarOpen: !state.isSidebarOpen));
  }

  void toggleInspector() {
    _commitState(state.copyWith(isInspectorOpen: !state.isInspectorOpen));
  }

  void toggleFloatingToolbar() {
    _commitState(
      state.copyWith(
        isFloatingToolbarVisible: !state.isFloatingToolbarVisible,
      ),
    );
  }

  void toggleTheme() {
    final next = state.themeMode == ThemeMode.light
        ? ThemeMode.dark
        : ThemeMode.light;
    _commitState(state.copyWith(themeMode: next));
  }

  void toggleTreeExpand(String pageId) {
    final expanded = Set<String>.from(state.expandedTreeIds);
    if (!expanded.add(pageId)) {
      expanded.remove(pageId);
    }
    _commitState(state.copyWith(expandedTreeIds: expanded));
  }

  void toggleTodo(String blockId, {String? pageId}) {
    final doc = state.documents[pageId ?? state.activePageId];
    if (doc == null) return;
    final updatedBlocks = doc.blocks
        .map(
          (b) => b.id == blockId && b.type == NoteBlockType.todo
              ? b.copyWith(checked: !b.checked)
              : b,
        )
        .toList();
    _replaceDocument(
      doc.copyWith(blocks: updatedBlocks, updatedLabel: '更新于 刚刚'),
    );
  }

  void updateBlockContent(String pageId, String blockId, NoteText content) {
    final doc = state.documents[pageId];
    if (doc == null) return;
    final index = doc.blocks.indexWhere((block) => block.id == blockId);
    if (index < 0 || doc.blocks[index].content.sameAs(content)) return;
    final blocks = List<NoteBlock>.of(doc.blocks);
    blocks[index] = blocks[index].copyWith(content: content);
    _replaceDocument(doc.copyWith(blocks: blocks, updatedLabel: '更新于 刚刚'));
  }

  void updateCodeLanguage(String pageId, String blockId, String language) {
    final doc = state.documents[pageId];
    if (doc == null) return;
    final index = doc.blocks.indexWhere((block) => block.id == blockId);
    if (index < 0) return;
    final block = doc.blocks[index];
    if (block.type != NoteBlockType.code) return;
    final info = block.codeInfo.trimLeft();
    final suffixStart = info.indexOf(RegExp(r'\s'));
    final suffix = suffixStart < 0 ? '' : info.substring(suffixStart);
    final nextInfo = language == 'auto' && suffix.isEmpty
        ? ''
        : '$language$suffix';
    if (nextInfo == block.codeInfo) return;
    final blocks = List<NoteBlock>.of(doc.blocks);
    blocks[index] = block.copyWith(codeInfo: nextInfo);
    _replaceDocument(doc.copyWith(blocks: blocks, updatedLabel: '更新于 刚刚'));
  }

  void moveBlockByOffset(String pageId, String blockId, int delta) {
    final doc = state.documents[pageId];
    if (doc == null || delta == 0) return;
    final blocks = List<NoteBlock>.of(doc.blocks);
    final index = blocks.indexWhere((block) => block.id == blockId);
    if (index < 0) return;
    final next = (index + delta).clamp(0, blocks.length - 1);
    if (next == index) return;
    blocks.insert(next, blocks.removeAt(index));
    _replaceDocument(doc.copyWith(blocks: blocks, updatedLabel: '更新于 刚刚'));
  }

  void moveBlock(
    String pageId,
    String blockId,
    String targetId, {
    required bool after,
  }) {
    final doc = state.documents[pageId];
    if (doc == null || blockId == targetId) return;
    final blocks = List<NoteBlock>.of(doc.blocks);
    final from = blocks.indexWhere((block) => block.id == blockId);
    final target = blocks.indexWhere((block) => block.id == targetId);
    if (from < 0 || target < 0) return;
    final to = target + (after ? 1 : 0) - (from < target ? 1 : 0);
    if (from == to) return;
    blocks.insert(to, blocks.removeAt(from));
    _replaceDocument(doc.copyWith(blocks: blocks, updatedLabel: '更新于 刚刚'));
  }

  NoteDocument? documentForMarkdownPath(String filePath) {
    for (final doc in state.documents.values) {
      final source = doc.markdownSource;
      if (source != null &&
          (source.path == filePath || path.equals(source.path, filePath))) {
        return doc;
      }
    }
    return null;
  }

  void openMarkdown(String filePath, String source, {String? displayName}) {
    final existing = documentForMarkdownPath(filePath);
    if (existing != null) {
      if (!existing.hasMarkdownChanges &&
          existing.markdownSource!.source != source) {
        final blocks = MarkdownCodec().decode(source, existing.id);
        _replaceDocument(
          existing.copyWith(
            blocks: blocks,
            updatedLabel: '从本地打开',
            markdownSource: MarkdownSource(
              path: filePath,
              source: source,
              savedBlocks: blocks,
              displayName: displayName ?? existing.markdownSource?.displayName,
            ),
          ),
        );
      }
      openPage(existing.id);
      return;
    }
    _addMarkdownDocument(filePath, source, '从本地打开', displayName: displayName);
  }

  void importMarkdown(String fileName, String source) =>
      _addMarkdownDocument(fileName, source, '从浏览器导入', displayName: fileName);

  void _addMarkdownDocument(
    String filePath,
    String source,
    String label, {
    String? displayName,
  }) {
    final counter = state.nextIdCounter;
    final id = 'page-$counter';
    final blocks = MarkdownCodec().decode(source, id);
    final doc = NoteDocument(
      id: id,
      title: path.basenameWithoutExtension(displayName ?? filePath),
      badge: 'Markdown',
      icon: NoteIconKind.file,
      tags: const [],
      updatedLabel: label,
      blocks: blocks,
      markdownSource: MarkdownSource(
        path: filePath,
        source: source,
        savedBlocks: blocks,
        displayName: displayName,
      ),
    );
    _replaceDocument(doc, nextCounter: counter + 1);
    openPage(id);
  }

  void markMarkdownSaved(
    NoteDocument snapshot,
    String filePath,
    String source, {
    String? displayName,
  }) {
    final current = state.documents[snapshot.id];
    if (current == null) return;
    _replaceDocument(
      current.copyWith(
        markdownSource: MarkdownSource(
          path: filePath,
          source: source,
          savedBlocks: snapshot.blocks,
          displayName: displayName ?? current.markdownSource?.displayName,
        ),
      ),
    );
  }

  void insertBlock(
    NoteBlockType type, {
    String? customText,
    String? targetPageId,
  }) {
    final doc = state.activeDocument;
    final counter = state.nextIdCounter;
    final blockId = 'blk-$counter';

    final NoteBlock newBlock = switch (type) {
      NoteBlockType.paragraph => NoteBlock(
        id: blockId,
        type: NoteBlockType.paragraph,
        text: customText ?? '这是一段新添加的块级正文。',
      ),
      NoteBlockType.heading2 => NoteBlock(
        id: blockId,
        type: NoteBlockType.heading2,
        text: customText ?? '新增章节小标题',
      ),
      NoteBlockType.todo => NoteBlock(
        id: blockId,
        type: NoteBlockType.todo,
        checked: false,
        text: customText ?? '新建待办事项（点击可勾选）',
      ),
      NoteBlockType.callout => NoteBlock(
        id: blockId,
        type: NoteBlockType.callout,
        text: customText ?? '这是一张新插入的暖调提示卡片块。',
      ),
      NoteBlockType.code => NoteBlock(
        id: blockId,
        type: NoteBlockType.code,
        text: customText ?? '// MonoNote 代码片段\nfinal ready = true;',
      ),
      NoteBlockType.markdown => NoteBlock(
        id: blockId,
        type: NoteBlockType.markdown,
        text: customText ?? '',
      ),
      NoteBlockType.subpageCard => () {
        final target =
            state.documents[targetPageId ?? 'daily'] ??
            state.documents.values.first;
        return NoteBlock(
          id: blockId,
          type: NoteBlockType.subpageCard,
          targetPageId: target.id,
          targetTitle: target.title,
          targetExcerpt: '点击卡片即可直接在画布内完成层级跳转…',
          targetIcon: target.icon,
          targetIconColor: target.iconColor,
        );
      }(),
    };

    _replaceDocument(
      doc.copyWith(blocks: [...doc.blocks, newBlock], updatedLabel: '更新于 刚刚'),
      nextCounter: counter + 1,
    );
  }

  void updateDocumentTitle(String newTitle, {String? pageId}) {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    final targetId = pageId ?? state.activePageId;
    final doc = state.documents[targetId];
    if (doc == null) return;
    _updateDocumentAndReferences(
      doc.copyWith(title: trimmed, updatedLabel: '更新于 刚刚'),
      targetTitle: trimmed,
    );
  }

  void updateDocumentIcon(
    NoteIconKind icon, {
    NoteIconColor? color,
    String? pageId,
  }) {
    final targetId = pageId ?? state.activePageId;
    final doc = state.documents[targetId];
    if (doc == null) return;
    final nextColor = color ?? doc.iconColor;
    if (doc.icon == icon && doc.iconColor == nextColor) return;
    _updateDocumentAndReferences(
      doc.copyWith(
        icon: icon,
        iconColor: nextColor,
        updatedLabel: '更新于 刚刚',
      ),
      targetIcon: icon,
      targetIconColor: nextColor,
    );
  }

  void _updateDocumentAndReferences(
    NoteDocument updated, {
    String? targetTitle,
    NoteIconKind? targetIcon,
    NoteIconColor? targetIconColor,
  }) {
    final docs = Map<String, NoteDocument>.from(state.documents);
    docs[updated.id] = updated;
    for (final entry in docs.entries.toList()) {
      if (entry.key == updated.id) continue;
      final hasRef = entry.value.blocks.any(
        (b) =>
            b.type == NoteBlockType.subpageCard &&
            b.targetPageId == updated.id,
      );
      if (!hasRef) continue;
      docs[entry.key] = entry.value.copyWith(
        blocks: [
          for (final block in entry.value.blocks)
            if (block.type == NoteBlockType.subpageCard &&
                block.targetPageId == updated.id)
              block.copyWith(
                targetTitle: targetTitle ?? block.targetTitle,
                targetIcon: targetIcon ?? block.targetIcon,
                targetIconColor: targetIconColor ?? block.targetIconColor,
              )
            else
              block,
        ],
      );
    }
    _commitState(state.copyWith(documents: docs));
  }

  void deleteBlock(String blockId, {String? pageId}) {
    final doc = state.documents[pageId ?? state.activePageId];
    if (doc == null || !doc.blocks.any((block) => block.id == blockId)) return;
    final updatedBlocks = doc.blocks.where((b) => b.id != blockId).toList();
    _replaceDocument(
      doc.copyWith(blocks: updatedBlocks, updatedLabel: '更新于 刚刚'),
    );
  }

  /// Creates a new top-level or child page and opens it immediately.
  String createPage({String? parentId, String? title}) {
    final counter = state.nextIdCounter;
    final pageId = 'page-$counter';
    final docs = Map<String, NoteDocument>.from(state.documents);

    final newDoc = NoteDocument(
      id: pageId,
      parentId: parentId,
      title: title ?? '未命名笔记 $counter',
      badge: '新建文档',
      icon: NoteIconKind.file,
      tags: const ['#随记'],
      updatedLabel: '更新于 刚刚',
      blocks: [
        NoteBlock(
          id: 'blk-$counter-init',
          type: NoteBlockType.paragraph,
          text: '在这里开始记录你的想法，或在下方输入 / 插入更多块级元素。',
        ),
      ],
    );
    docs[pageId] = newDoc;

    final expanded = Set<String>.from(state.expandedTreeIds);
    if (parentId != null && docs.containsKey(parentId)) {
      final parent = docs[parentId]!;
      docs[parentId] = parent.copyWith(
        childrenIds: [...parent.childrenIds, pageId],
      );
      expanded.add(parentId);
    }

    final tabs = List<String>.from(state.openTabs);
    if (tabs.length >= 5) {
      tabs.removeLast();
    }
    tabs.add(pageId);

    _commitState(
      state.copyWith(
        documents: docs,
        openTabs: tabs,
        activePageId: pageId,
        expandedTreeIds: expanded,
        nextIdCounter: counter + 1,
      ),
    );
    return pageId;
  }

  void deletePage(String pageId) {
    if (state.documents.length <= 1 || !state.documents.containsKey(pageId)) {
      return;
    }
    final docs = Map<String, NoteDocument>.from(state.documents);
    final removed = docs.remove(pageId)!;

    // Detach from parent and re-parent any orphaned children to the removed page's parent.
    if (removed.parentId case final parentId?
        when docs.containsKey(parentId)) {
      final parent = docs[parentId]!;
      docs[parentId] = parent.copyWith(
        childrenIds: [
          for (final id in parent.childrenIds)
            if (id != pageId) id,
          for (final childId in removed.childrenIds)
            if (docs.containsKey(childId)) childId,
        ],
      );
    }
    for (final childId in removed.childrenIds) {
      if (docs[childId] case final child?) {
        docs[childId] = child.copyWith(parentId: removed.parentId);
      }
    }

    final tabs = state.openTabs.where((id) => id != pageId).toList();
    if (tabs.isEmpty) {
      tabs.add(docs.keys.first);
    }
    final nextActive = state.activePageId == pageId
        ? tabs.first
        : state.activePageId;
    final expanded = Set<String>.from(state.expandedTreeIds)..remove(pageId);

    _commitState(
      state.copyWith(
        documents: docs,
        openTabs: tabs,
        activePageId: nextActive,
        expandedTreeIds: expanded,
      ),
    );
  }

  void _replaceDocument(NoteDocument updated, {int? nextCounter}) {
    final docs = Map<String, NoteDocument>.from(state.documents);
    docs[updated.id] = updated;
    _commitState(
      state.copyWith(
        documents: docs,
        nextIdCounter: nextCounter ?? state.nextIdCounter,
      ),
    );
  }
}

final workspaceProvider = NotifierProvider<WorkspaceController, WorkspaceState>(
  WorkspaceController.new,
);
