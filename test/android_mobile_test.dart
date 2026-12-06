import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mononote/app/app.dart';
import 'package:mononote/features/editor/widgets/paper_editor_canvas.dart';
import 'package:mononote/features/notes/data/android_document_channel.dart';
import 'package:mononote/features/notes/data/markdown_file_native.dart'
    as native_files;
import 'package:mononote/features/notes/data/workspace_storage.dart';
import 'package:mononote/features/notes/data/workspace_storage_native.dart';
import 'package:mononote/features/notes/models/note_models.dart';
import 'package:mononote/features/notes/models/note_text.dart';
import 'package:mononote/features/notes/state/workspace_controller.dart';
import 'package:mononote/features/sidebar/widgets/floating_sidebar.dart';

void main() {
  Future<ProviderContainer> pumpPhone(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    FakeViewPadding viewInsets = FakeViewPadding.zero,
    WorkspaceStorage? storage,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = viewInsets;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    final container = ProviderContainer(
      overrides: [
        if (storage != null) workspaceStorageProvider.overrideWithValue(storage),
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
    return container;
  }

  testWidgets('adapts shell into drawer layout on narrow Android phone', (
    tester,
  ) async {
    final container = await pumpPhone(tester);

    expect(find.byType(FloatingSidebar), findsNothing);
    expect(find.text('+ 插入块'), findsOneWidget);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.drawerScrimColor, Colors.transparent);

    await tester.tap(find.byIcon(LucideIcons.panelLeft));
    await tester.pumpAndSettle();
    expect(find.byType(FloatingSidebar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('drawer-frosted-scrim')),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('新建笔记页面'));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).activeDocument.title, '未命名笔记 1');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'command palette avoids overflow when soft keyboard is open on phone',
    (tester) async {
      await pumpPhone(
        tester,
        size: const Size(390, 680),
        viewInsets: const FakeViewPadding(bottom: 300),
      );

      await tester.tap(find.byIcon(LucideIcons.search));
      await tester.pumpAndSettle();
      expect(find.text('新建空白笔记页面'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('command-palette-close')));
      await tester.pumpAndSettle();
      expect(find.text('新建空白笔记页面'), findsNothing);
    },
  );

  testWidgets('supports touch focus delete and grip action menu reordering', (
    tester,
  ) async {
    final container = await pumpPhone(tester);
    final controller = container.read(workspaceProvider.notifier);
    controller.openPage('tokens');
    await tester.pumpAndSettle();

    final firstBlockId = container
        .read(workspaceProvider)
        .activeDocument
        .blocks
        .first
        .id;

    // Tapping inside an editable block reveals its delete button without
    // losing focus when the delete button itself is tapped.
    await tester.tap(find.byKey(ValueKey('block-edit-$firstBlockId')));
    await tester.pumpAndSettle();
    final deleteButton = find.byKey(ValueKey('block-delete-$firstBlockId'));
    expect(deleteButton, findsOneWidget);

    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    expect(
      container
          .read(workspaceProvider)
          .activeDocument
          .blocks
          .any((b) => b.id == firstBlockId),
      isFalse,
    );

    // Tapping a block grip opens the touch-friendly block action menu.
    final nextFirstId = container
        .read(workspaceProvider)
        .activeDocument
        .blocks
        .first
        .id;
    await tester.tap(find.byKey(ValueKey('block-grip-$nextFirstId')));
    await tester.pumpAndSettle();
    expect(find.text('下移一块'), findsOneWidget);

    await tester.tap(find.text('下移一块'));
    await tester.pumpAndSettle();
    expect(
      container.read(workspaceProvider).activeDocument.blocks[1].id,
      nextFirstId,
    );
  });

  testWidgets('renames active note and dismisses inspector via scrim tap', (
    tester,
  ) async {
    final container = await pumpPhone(tester);

    await tester.tap(find.byKey(const ValueKey('rename-note-vision')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '安卓随记手册',
    );
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).activeDocument.title, '安卓随记手册');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(LucideIcons.alignLeft));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).isInspectorOpen, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('inspector-frosted-scrim')),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    await tester.tapAt(const Offset(24, 300));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).isInspectorOpen, isFalse);
  });

  testWidgets(
    'changes active note icon and color and syncs referencing subpage cards',
    (tester) async {
      final container = await pumpPhone(tester);
      container.read(workspaceProvider.notifier).openPage('tokens');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('change-icon-tokens')));
      await tester.pumpAndSettle();
      expect(find.text('选择页面图标'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('icon-option-rocket')));
      await tester.pumpAndSettle();
      expect(find.text('选择页面图标'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('icon-color-slate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('icon-picker-done')));
      await tester.pumpAndSettle();
      expect(find.text('选择页面图标'), findsNothing);

      final state = container.read(workspaceProvider);
      expect(state.documents['tokens']!.icon, NoteIconKind.rocket);
      expect(state.documents['tokens']!.iconColor, NoteIconColor.slate);
      final visionCard = state.documents['vision']!.blocks.firstWhere(
        (block) => block.targetPageId == 'tokens',
      );
      expect(visionCard.targetIcon, NoteIconKind.rocket);
      expect(visionCard.targetIconColor, NoteIconColor.slate);
      expect(tester.takeException(), isNull);
    },
  );

  test('FileWorkspaceStorage round-trips WorkspaceState JSON on disk', () async {
    final dir = Directory.systemTemp.createTempSync('mononote-storage-test-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = FileWorkspaceStorage(resolveDirectory: () async => dir.path);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(workspaceProvider.notifier);
    controller.toggleTheme();
    controller.openMarkdown(
      'content://docs/42',
      '# 笔记\n\n原始内容\n',
      displayName: '安卓日记.md',
    );
    final opened = container.read(workspaceProvider).activeDocument;
    controller.updateBlockContent(
      opened.id,
      opened.blocks.last.id,
      const NoteText.plain('离线编辑后的内容'),
    );
    controller.updateDocumentIcon(NoteIconKind.star, color: NoteIconColor.sage);

    final state1 = container.read(workspaceProvider);
    controller.updateBlockContent(
      opened.id,
      opened.blocks.last.id,
      const NoteText.plain('离线编辑后的内容-并发写入验证'),
    );
    final state2 = container.read(workspaceProvider);

    await Future.wait([storage.save(state1), storage.save(state2)]);
    final restored = await storage.load();
    expect(restored, isNotNull);
    expect(restored!.themeMode, ThemeMode.dark);
    expect(restored.activeDocument.title, '安卓日记');
    expect(restored.activeDocument.blocks.last.text, '离线编辑后的内容-并发写入验证');
    expect(restored.activeDocument.icon, NoteIconKind.star);
    expect(restored.activeDocument.iconColor, NoteIconColor.sage);
    expect(restored.activeDocument.markdownSource?.fileName, '安卓日记.md');
    expect(restored.activeDocument.hasMarkdownChanges, isTrue);
  });

  testWidgets('hydrates saved workspace edits into MonoNoteApp on startup', (
    tester,
  ) async {
    final memoryStorage = _MemoryWorkspaceStorage();
    final container1 = await pumpPhone(tester, storage: memoryStorage);
    final controller1 = container1.read(workspaceProvider.notifier);
    controller1.toggleTheme();
    controller1.openMarkdown(
      'content://docs/42',
      '# 笔记\n\n原始内容\n',
      displayName: '安卓日记.md',
    );
    final opened = container1.read(workspaceProvider).activeDocument;
    controller1.updateBlockContent(
      opened.id,
      opened.blocks.last.id,
      const NoteText.plain('离线编辑后的内容'),
    );
    await controller1.flushSave();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final container2 = ProviderContainer(
      overrides: [workspaceStorageProvider.overrideWithValue(memoryStorage)],
    );
    addTearDown(container2.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container2,
        child: const MonoNoteApp(key: ValueKey('restored-app')),
      ),
    );
    await tester.pumpAndSettle();

    final restored = container2.read(workspaceProvider);
    expect(restored.themeMode, ThemeMode.dark);
    expect(restored.activeDocument.title, '安卓日记');
    expect(restored.activeDocument.markdownSource?.fileName, '安卓日记.md');
    expect(restored.activeDocument.hasMarkdownChanges, isTrue);
    expect(
      find.descendant(
        of: find.byType(PaperEditorCanvas),
        matching: find.text('未保存'),
      ),
      findsOneWidget,
    );
  });

  test('AndroidDocumentChannel opens SAF content URIs and shares files', () async {
    const channelName = 'com.mononote/android_files_test';
    const methodChannel = MethodChannel(channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];

    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'openMarkdownDocument' => <String, Object?>{
          'uri': 'content://com.android.externalstorage.documents/document/7',
          'name': '移动笔记.md',
          'bytes': Uint8List.fromList(utf8.encode('# 云端标题\n\n你好安卓\n')),
        },
        'shareFile' => true,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(methodChannel, null));

    const androidChannel = AndroidDocumentChannel(channel: methodChannel);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(workspaceProvider.notifier);

    await native_files.openMarkdownFromPlatform(
      controller,
      androidChannel: androidChannel,
    );
    final doc = container.read(workspaceProvider).activeDocument;
    expect(doc.title, '移动笔记');
    expect(doc.markdownSource?.fileName, '移动笔记.md');
    expect(doc.blocks.last.text, '你好安卓');

    await native_files.shareMarkdown(
      () => container.read(workspaceProvider),
      androidChannel: androidChannel,
    );
    expect(calls.last.method, 'shareFile');
    final args = calls.last.arguments as Map<Object?, Object?>;
    expect(args['fileName'], '移动笔记.md');
    expect(args['mimeType'], 'text/markdown');
  });

  testWidgets('compact phone capsule switches tabs via swipe and bottom sheet', (
    tester,
  ) async {
    final container = await pumpPhone(tester);

    expect(find.byKey(const ValueKey('compact-tab-capsule')), findsOneWidget);
    final badgeSize = tester.getSize(
      find.byKey(const ValueKey('compact-tab-count-badge')),
    );
    expect(badgeSize.height, 18);
    expect(badgeSize.width, greaterThanOrEqualTo(18));
    expect(find.byKey(const ValueKey('tab-close-vision')), findsNothing);
    expect(container.read(workspaceProvider).openTabs.length, 2);

    await tester.drag(
      find.byKey(const ValueKey('compact-tab-capsule')),
      const Offset(-80, 0),
    );
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).activePageId, 'tokens');

    await tester.drag(
      find.byKey(const ValueKey('compact-tab-capsule')),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).activePageId, 'vision');

    await tester.tap(find.byKey(const ValueKey('compact-tab-capsule')));
    await tester.pumpAndSettle();
    expect(find.text('已打开页签 (2)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mobile-tab-item-tokens')));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).activePageId, 'tokens');
    expect(find.text('已打开页签 (2)'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('compact-tab-capsule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-tab-close-tokens')));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).openTabs, ['vision']);
    expect(find.text('已打开页签 (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mobile-tabs-new')));
    await tester.pumpAndSettle();
    expect(container.read(workspaceProvider).openTabs.length, 2);
    expect(container.read(workspaceProvider).activeDocument.title, '未命名笔记 1');
    expect(tester.takeException(), isNull);
  });
}

class _MemoryWorkspaceStorage implements WorkspaceStorage {
  Map<String, Object?>? _snapshot;

  @override
  Future<WorkspaceState?> load() async =>
      _snapshot == null ? null : WorkspaceState.fromJson(_snapshot!);

  @override
  Future<void> save(WorkspaceState state) async {
    _snapshot = state.toJson();
  }
}
