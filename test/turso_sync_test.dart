import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mononote/app/app.dart';
import 'package:mononote/features/notes/data/turso_client.dart';
import 'package:mononote/features/notes/data/turso_config.dart';
import 'package:mononote/features/notes/data/turso_workspace_storage.dart';
import 'package:mononote/features/notes/data/workspace_merge.dart';
import 'package:mononote/features/notes/models/note_models.dart';
import 'package:mononote/features/notes/models/note_text.dart';
import 'package:mononote/features/notes/state/turso_sync_controller.dart';
import 'package:mononote/features/notes/state/workspace_controller.dart';

void main() {
  test('TursoConfig normalizes libsql:// URL to /v2/pipeline HTTPS endpoint', () {
    const config = TursoConfig(
      url: 'libsql://notebook-kongvalley.aws-ap-northeast-1.turso.io/',
      token: 'secret-token',
    );
    expect(
      config.pipelineUri.toString(),
      'https://notebook-kongvalley.aws-ap-northeast-1.turso.io/v2/pipeline',
    );
    expect(config.isConfigured, isTrue);
    expect(const TursoConfig(token: '').isConfigured, isFalse);
  });

  test('TursoClient formats Hrana v2 request and surfaces 401 errors', () async {
    late Map<String, Object?> sentPayload;
    String? sentAuth;
    final mockHttp = MockClient((request) async {
      sentAuth = request.headers['Authorization'];
      sentPayload = jsonDecode(request.body) as Map<String, Object?>;
      return http.Response(
        jsonEncode({
          'results': [
            {
              'type': 'ok',
              'response': {
                'type': 'execute',
                'result': {
                  'cols': [
                    {'name': 'note_count', 'decltype': 'INTEGER'},
                  ],
                  'rows': [
                    [
                      {'type': 'integer', 'value': '4'},
                    ],
                  ],
                  'affected_row_count': 0,
                },
              },
            },
            {
              'type': 'ok',
              'response': {'type': 'close'},
            },
          ],
        }),
        200,
      );
    });

    final client = TursoClient(httpClient: mockHttp);
    final results = await client.executePipeline(
      const TursoConfig(token: 'demo-tok'),
      const [TursoStatement('SELECT COUNT(*) AS note_count FROM notes')],
    );
    expect(sentAuth, 'Bearer demo-tok');
    expect((sentPayload['requests'] as List).length, 2);
    expect(results.single.rows.single['note_count'], 4);

    final unauthorizedClient = TursoClient(
      httpClient: MockClient((_) async => http.Response('Unauthorized', 401)),
    );
    await expectLater(
      () => unauthorizedClient.executePipeline(
        const TursoConfig(token: 'bad-tok'),
        const [TursoStatement('SELECT 1')],
      ),
      throwsA(
        isA<TursoException>().having((e) => e.statusCode, 'statusCode', 401),
      ),
    );
  });

  test(
    'TursoWorkspaceRepository saves incrementally and round-trips state',
    () async {
      final db = _FakeTursoPipelineServer();
      final repo = TursoWorkspaceRepository(
        client: TursoClient(httpClient: db.client),
      );
      const config = TursoConfig(token: 'live-test-token');

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(workspaceProvider.notifier);
      controller.toggleTheme();
      controller.updateDocumentIcon(
        NoteIconKind.rocket,
        color: NoteIconColor.slate,
        pageId: 'tokens',
      );
      final createdId = controller.createPage(title: 'Turso 同步测试页');
      final createdDoc = container.read(workspaceProvider).documents[createdId]!;
      controller.updateBlockContent(
        createdId,
        createdDoc.blocks.first.id,
        const NoteText.plain('云端持久化块内容'),
      );

      final initialState = container.read(workspaceProvider);
      await repo.save(config, initialState);
      expect(db.notes.length, initialState.documents.length);
      expect(db.executedStatements.any((s) => s.contains('CREATE TABLE')), isTrue);

      db.executedStatements.clear();
      controller.updateBlockContent(
        createdId,
        createdDoc.blocks.first.id,
        const NoteText.plain('二次增量修改'),
      );
      final secondState = container.read(workspaceProvider);
      await repo.save(config, secondState);

      final noteUpserts = db.executedStatements
          .where((s) => s.startsWith('INSERT INTO mononote_notes'))
          .toList();
      expect(noteUpserts.length, 1);

      final freshRepo = TursoWorkspaceRepository(
        client: TursoClient(httpClient: db.client),
      );
      final restored = await freshRepo.load(config);
      expect(restored, isNotNull);
      expect(restored!.themeMode, ThemeMode.dark);
      expect(restored.documents['tokens']!.icon, NoteIconKind.rocket);
      expect(restored.documents['tokens']!.iconColor, NoteIconColor.slate);
      expect(restored.documents[createdId]!.blocks.first.text, '二次增量修改');
    },
  );

  testWidgets('connects to Turso from sync dialog and updates footer status', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1240, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = _FakeTursoPipelineServer();
    final configStore = _MemoryTursoConfigStore();
    final container = ProviderContainer(
      overrides: [
        tursoClientProvider.overrideWithValue(TursoClient(httpClient: db.client)),
        tursoConfigStoreProvider.overrideWithValue(configStore),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MonoNoteApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('本地工作区'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('turso-sync-trigger')));
    await tester.pumpAndSettle();

    expect(find.text('Turso 云端同步'), findsOneWidget);
    expect(
      find.text('libsql://notebook-kongvalley.aws-ap-northeast-1.turso.io'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('turso-token-field')),
      'test-bearer-token',
    );
    await tester.tap(find.byKey(const ValueKey('turso-connect-btn')));
    await tester.pumpAndSettle();

    expect(find.textContaining('已初始化云端表结构并上传'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('turso-dialog-close')));
    await tester.pumpAndSettle();

    expect(find.text('Turso 已同步'), findsOneWidget);
    expect(configStore.saved?.token, 'test-bearer-token');
    expect(db.notes.length, container.read(workspaceProvider).documents.length);
  });

  testWidgets('auto-syncs on compact mobile launch before sidebar drawer opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = _FakeTursoPipelineServer();
    final repo = TursoWorkspaceRepository(client: TursoClient(httpClient: db.client));
    final cloudController = ProviderContainer();
    addTearDown(cloudController.dispose);
    final notifier = cloudController.read(workspaceProvider.notifier);
    final syncedPageId = notifier.createPage(title: '手机自动同步页面');
    notifier.updateBlockContent(
      syncedPageId,
      cloudController.read(workspaceProvider).documents[syncedPageId]!.blocks.first.id,
      const NoteText.plain('移动端首屏直接拉取到云端内容'),
    );
    await repo.save(const TursoConfig(token: 'mobile-token'), cloudController.read(workspaceProvider));

    final configStore = _MemoryTursoConfigStore()
      ..saved = const TursoConfig(token: 'mobile-token');
    final phoneContainer = ProviderContainer(
      overrides: [
        tursoClientProvider.overrideWithValue(TursoClient(httpClient: db.client)),
        tursoConfigStoreProvider.overrideWithValue(configStore),
      ],
    );
    addTearDown(phoneContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: phoneContainer,
        child: const MonoNoteApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('手机自动同步页面'), findsWidgets);
    expect(find.textContaining('移动端首屏直接拉取到云端内容'), findsOneWidget);
    expect(phoneContainer.read(tursoSyncProvider).phase, TursoSyncPhase.synced);
  });

  testWidgets('merges multi-device offline creations and edits without deleting remote notes', (
    tester,
  ) async {
    final db = _FakeTursoPipelineServer();
    final repoB = TursoWorkspaceRepository(client: TursoClient(httpClient: db.client));

    // Seed cloud from Device B with an edit on `tokens` and a brand-new page.
    final devB = ProviderContainer();
    addTearDown(devB.dispose);
    final ctrlB = devB.read(workspaceProvider.notifier);
    ctrlB.updateBlockContent(
      'tokens',
      devB.read(workspaceProvider).documents['tokens']!.blocks.first.id,
      const NoteText.plain('设备 B 离线修改的 tokens'),
    );
    final pageBId = ctrlB.createPage(title: '设备 B 离线新建笔记');
    await repoB.save(const TursoConfig(token: 'tok'), devB.read(workspaceProvider));

    // Device A starts independently, edits `vision`, and creates another page.
    final configStoreA = _MemoryTursoConfigStore();
    final devA = ProviderContainer(
      overrides: [
        tursoClientProvider.overrideWithValue(TursoClient(httpClient: db.client)),
        tursoConfigStoreProvider.overrideWithValue(configStoreA),
      ],
    );
    addTearDown(devA.dispose);
    final ctrlA = devA.read(workspaceProvider.notifier);
    ctrlA.updateBlockContent(
      'vision',
      devA.read(workspaceProvider).documents['vision']!.blocks.first.id,
      const NoteText.plain('设备 A 离线修改的 vision'),
    );
    final pageAId = ctrlA.createPage(title: '设备 A 离线新建笔记');

    final message = await devA.read(tursoSyncProvider.notifier).connectAndSync(
      url: TursoConfig.defaultUrl,
      token: 'tok',
      autoSync: true,
    );

    final merged = devA.read(workspaceProvider);
    expect(merged.documents.containsKey(pageAId), isTrue);
    expect(merged.documents.containsKey(pageBId), isTrue);
    expect(merged.documents['vision']!.blocks.first.text, '设备 A 离线修改的 vision');
    expect(merged.documents['tokens']!.blocks.first.text, '设备 B 离线修改的 tokens');
    expect(devA.read(tursoSyncProvider).hasConflicts, isFalse);
    expect(message, contains('Turso'));
    expect(db.notes.containsKey(pageAId), isTrue);
    expect(db.notes.containsKey(pageBId), isTrue);
  });

  test('preserves a conflict copy when local and cloud modify the same synced note', () {
    final baseDocs = seedMonoNoteDocuments();
    final baseHashes = {
      for (final e in baseDocs.entries) e.key: stableNoteSyncHash(e.value),
    };
    final baseToken = baseDocs['tokens']!;

    final local = WorkspaceState(
      documents: {
        ...baseDocs,
        'tokens': baseToken.copyWith(
          updatedAt: 2000,
          blocks: [
            baseToken.blocks.first.copyWith(content: const NoteText.plain('本机较新修改')),
            ...baseToken.blocks.skip(1),
          ],
        ),
      },
      openTabs: const ['vision', 'tokens'],
      activePageId: 'tokens',
      expandedTreeIds: const {'vision'},
      syncedNoteHashes: baseHashes,
    );

    final cloudToken = baseToken.copyWith(
      updatedAt: 1000,
      blocks: [
        baseToken.blocks.first.copyWith(content: const NoteText.plain('云端较旧修改')),
        ...baseToken.blocks.skip(1),
      ],
    );
    final cloudDocs = {...baseDocs, 'tokens': cloudToken};
    final cloud = TursoCloudSnapshot(
      workspace: WorkspaceState(
        documents: cloudDocs,
        openTabs: const ['vision', 'tokens'],
        activePageId: 'tokens',
        expandedTreeIds: const {'vision'},
      ),
      noteHashes: {
        for (final e in cloudDocs.entries) e.key: stableNoteSyncHash(e.value),
      },
      tombstones: const {},
    );

    final res = mergeWorkspaceStates(
      local: local,
      cloud: cloud,
      localHasUserMutated: true,
      now: DateTime(2026, 12, 6, 17, 45),
    );

    expect(res.report.hasConflicts, isTrue);
    expect(res.mergedState.documents['tokens']!.blocks.first.text, '本机较新修改');
    final copy = res.mergedState.documents.values.singleWhere(
      (d) => d.badge == '冲突副本',
    );
    expect(copy.title, contains('冲突副本 17:45'));
    expect(copy.blocks.first.text, '云端较旧修改');
    expect(res.noteIdsToUpload, containsAll(['tokens', copy.id]));
  });

  test('applies deletion tombstones while protecting newer offline edits and offline pre-delete work', () {
    final baseDocs = seedMonoNoteDocuments();
    final baseHashes = {
      for (final e in baseDocs.entries) e.key: stableNoteSyncHash(e.value),
    };

    // Remote deleted `daily` and `inbox` at t=5000.
    // Locally `daily` is untouched (`updatedAt=0`), while `inbox` was edited at t=9000,
    // and `tokens` had an offline edit at t=4000 BEFORE a remote delete at t=5000.
    final editedInbox = baseDocs['inbox']!.copyWith(
      updatedAt: 9000,
      blocks: [
        baseDocs['inbox']!.blocks.first.copyWith(content: const NoteText.plain('离线更新后应复活')),
      ],
    );
    final editedTokens = baseDocs['tokens']!.copyWith(
      updatedAt: 4000,
      blocks: [
        baseDocs['tokens']!.blocks.first.copyWith(content: const NoteText.plain('删前离线编辑')),
      ],
    );
    final local = WorkspaceState(
      documents: {
        ...baseDocs,
        'inbox': editedInbox,
        'tokens': editedTokens,
      },
      openTabs: const ['vision', 'daily', 'inbox', 'tokens'],
      activePageId: 'vision',
      expandedTreeIds: const {'vision'},
      syncedNoteHashes: baseHashes,
    );

    final cloudDocs = {
      for (final e in baseDocs.entries)
        if (e.key != 'daily' && e.key != 'inbox' && e.key != 'tokens') e.key: e.value,
    };
    final cloud = TursoCloudSnapshot(
      workspace: WorkspaceState(
        documents: cloudDocs,
        openTabs: const ['vision'],
        activePageId: 'vision',
        expandedTreeIds: const {'vision'},
      ),
      noteHashes: {
        for (final e in cloudDocs.entries) e.key: stableNoteSyncHash(e.value),
      },
      tombstones: const {
        'daily': 5000,
        'inbox': 5000,
        'tokens': 5000,
      },
    );

    final res = mergeWorkspaceStates(
      local: local,
      cloud: cloud,
      localHasUserMutated: true,
      now: DateTime(2026, 12, 6, 17, 50),
    );

    expect(res.mergedState.documents.containsKey('daily'), isFalse);
    expect(res.mergedState.documents['inbox']!.blocks.first.text, '离线更新后应复活');
    expect(res.noteIdsToUpload, contains('inbox'));
    expect(res.mergedState.documents.containsKey('tokens'), isFalse);
    final tokenCopy = res.mergedState.documents.values.singleWhere(
      (d) => d.badge == '冲突副本',
    );
    expect(tokenCopy.blocks.first.text, '删前离线编辑');
  });
}

class _MemoryTursoConfigStore implements TursoConfigStore {
  TursoConfig? saved;

  @override
  Future<void> clear() async => saved = null;

  @override
  Future<TursoConfig> load() async => saved ?? const TursoConfig();

  @override
  Future<void> save(TursoConfig config) async => saved = config;
}

class _FakeTursoPipelineServer {
  final Map<String, Map<String, Object?>> meta = {};
  final Map<String, Map<String, Object?>> notes = {};
  final List<Map<String, Object?>> blocks = [];
  final Map<String, int> tombstones = {};
  final List<String> executedStatements = [];

  MockClient get client => MockClient((request) async {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    final reqs = (body['requests'] as List).cast<Map<String, Object?>>();
    final results = <Map<String, Object?>>[];

    for (final req in reqs) {
      if (req['type'] == 'close') {
        results.add({
          'type': 'ok',
          'response': {'type': 'close'},
        });
        continue;
      }
      final stmt = req['stmt'] as Map<String, Object?>;
      final sql = (stmt['sql'] as String).trim();
      final args = [
        for (final raw in (stmt['args'] as List? ?? const []))
          _decodeArg(raw as Map<String, Object?>),
      ];
      executedStatements.add(sql);
      results.add(_execute(sql, args));
    }
    return http.Response.bytes(
      utf8.encode(jsonEncode({'results': results})),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
  });

  Map<String, Object?> _execute(String sql, List<Object?> args) {
    if (sql.startsWith('SELECT COUNT(*)')) {
      return _rowsResult(
        const ['note_count'],
        [
          [notes.length],
        ],
      );
    }
    if (sql.startsWith('SELECT * FROM mononote_workspace_meta')) {
      final rows = meta.values.toList();
      if (rows.isEmpty) return _rowsResult(const [], const []);
      final cols = rows.first.keys.toList();
      return _rowsResult(cols, [
        for (final r in rows) [for (final c in cols) r[c]],
      ]);
    }
    if (sql.startsWith('SELECT * FROM mononote_notes')) {
      final rows = notes.values.toList()
        ..sort((a, b) => (a['sort_order'] as int).compareTo(b['sort_order'] as int));
      if (rows.isEmpty) return _rowsResult(const [], const []);
      final cols = rows.first.keys.toList();
      return _rowsResult(cols, [
        for (final r in rows) [for (final c in cols) r[c]],
      ]);
    }
    if (sql.startsWith('SELECT * FROM mononote_blocks')) {
      if (blocks.isEmpty) return _rowsResult(const [], const []);
      final sorted = List<Map<String, Object?>>.from(blocks)
        ..sort((a, b) {
          final cmp = (a['note_id'] as String).compareTo(b['note_id'] as String);
          return cmp != 0
              ? cmp
              : (a['position'] as int).compareTo(b['position'] as int);
        });
      final cols = sorted.first.keys.toList();
      return _rowsResult(cols, [
        for (final r in sorted) [for (final c in cols) r[c]],
      ]);
    }
    if (sql.startsWith('INSERT INTO mononote_workspace_meta')) {
      meta[args[0] as String] = {
        'id': args[0],
        'active_page_id': args[1],
        'open_tabs_json': args[2],
        'expanded_tree_ids_json': args[3],
        'theme_mode': args[4],
        'is_sidebar_open': args[5],
        'is_floating_toolbar_visible': args[6],
        'next_id_counter': args[7],
        'updated_at': args[8],
      };
    } else if (sql.startsWith('INSERT INTO mononote_notes')) {
      notes[args[0] as String] = {
        'id': args[0],
        'parent_id': args[1],
        'title': args[2],
        'badge': args[3],
        'icon': args[4],
        'icon_color': args[5],
        'tags_json': args[6],
        'updated_label': args[7],
        'children_ids_json': args[8],
        'is_quick_link': args[9],
        'quick_count': args[10],
        'markdown_source_json': args[11],
        'sort_order': args[12],
        'updated_at': args[13],
      };
    } else if (sql.startsWith('INSERT INTO mononote_blocks')) {
      blocks.add({
        'note_id': args[0],
        'id': args[1],
        'position': args[2],
        'type': args[3],
        'content_json': args[4],
        'checked': args[5],
        'heading_level': args[6],
        'code_info': args[7],
        'original_markdown': args[8],
        'target_page_id': args[9],
        'target_title': args[10],
        'target_excerpt': args[11],
        'target_icon': args[12],
        'target_icon_color': args[13],
      });
    } else if (sql.startsWith('DELETE FROM mononote_blocks WHERE note_id = ?')) {
      blocks.removeWhere((b) => b['note_id'] == args[0]);
    } else if (sql.startsWith('DELETE FROM mononote_notes WHERE id = ?')) {
      notes.remove(args[0]);
    } else if (sql.startsWith('DELETE FROM mononote_blocks WHERE note_id NOT IN')) {
      final keep = args.toSet();
      blocks.removeWhere((b) => !keep.contains(b['note_id']));
    } else if (sql.startsWith('DELETE FROM mononote_notes WHERE id NOT IN')) {
      final keep = args.toSet();
      notes.removeWhere((k, _) => !keep.contains(k));
    } else if (sql.startsWith('SELECT note_id, deleted_at FROM mononote_note_tombstones')) {
      return _rowsResult(
        const ['note_id', 'deleted_at'],
        [
          for (final entry in tombstones.entries) [entry.key, entry.value],
        ],
      );
    } else if (sql.startsWith('INSERT INTO mononote_note_tombstones')) {
      final id = args[0] as String;
      final ts = args[1] as int;
      final prev = tombstones[id] ?? 0;
      tombstones[id] = ts > prev ? ts : prev;
    } else if (sql.startsWith('DELETE FROM mononote_note_tombstones WHERE note_id = ?')) {
      tombstones.remove(args[0]);
    }
    return _rowsResult(const [], const []);
  }

  Object? _decodeArg(Map<String, Object?> arg) => switch (arg['type']) {
    'null' => null,
    'integer' => int.parse(arg['value'] as String),
    'float' => (arg['value'] as num).toDouble(),
    _ => arg['value'],
  };

  Map<String, Object?> _rowsResult(List<String> cols, List<List<Object?>> rows) {
    return {
      'type': 'ok',
      'response': {
        'type': 'execute',
        'result': {
          'cols': [
            for (final c in cols) {'name': c, 'decltype': 'TEXT'},
          ],
          'rows': [
            for (final row in rows)
              [
                for (final v in row)
                  if (v == null)
                    {'type': 'null'}
                  else if (v is int)
                    {'type': 'integer', 'value': v.toString()}
                  else
                    {'type': 'text', 'value': v.toString()},
              ],
          ],
          'affected_row_count': 0,
        },
      },
    };
  }
}
