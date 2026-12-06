import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/mononote_shortcuts.dart';
import '../../../core/theme/mononote_tokens.dart';
import '../../../core/theme/mononote_typography.dart';
import '../../../core/widgets/frosted_glass_surface.dart';
import '../../../core/widgets/shortcuts_dialog.dart';
import '../../notes/data/markdown_files.dart';
import '../../notes/data/note_exports.dart';
import '../../notes/models/note_models.dart';
import '../../notes/presentation/turso_sync_dialog.dart';
import '../../notes/state/turso_sync_controller.dart';
import '../../notes/state/workspace_controller.dart';

/// Opens MonoNote's frosted global command palette (`Ctrl/Cmd + K`).
Future<void> showMonoCommandPalette(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final compact = size.width < 600 || size.height < 560;
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.24),
    builder: (_) => SafeArea(
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: compact ? 14 : 24,
          vertical: compact ? 16 : 48,
        ),
        alignment: Alignment.topCenter,
        child: _CommandPaletteModal(workspaceContext: context),
      ),
    ),
  );
}

class _CommandItem {
  const _CommandItem({
    required this.icon,
    this.iconColor,
    required this.label,
    required this.hint,
    required this.onExecute,
    this.isShortcutHint = false,
  });

  final IconData icon;
  final NoteIconColor? iconColor;
  final String label;
  final String hint;
  final VoidCallback onExecute;
  final bool isShortcutHint;
}

class _CommandPaletteModal extends ConsumerStatefulWidget {
  const _CommandPaletteModal({required this.workspaceContext});

  final BuildContext workspaceContext;

  @override
  ConsumerState<_CommandPaletteModal> createState() =>
      _CommandPaletteModalState();
}

class _CommandPaletteModalState extends ConsumerState<_CommandPaletteModal> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    final state = ref.watch(workspaceProvider);
    final syncState = ref.watch(tursoSyncProvider);
    final controller = ref.read(workspaceProvider.notifier);
    final syncController = ref.read(tursoSyncProvider.notifier);
    final files = ref.read(markdownFilesProvider);
    final exports = ref.read(noteExportsProvider);
    final platform = Theme.of(context).platform;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final touch =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final workspaceContext = widget.workspaceContext;

    _CommandItem command(
      MonoShortcut shortcut,
      IconData icon,
      VoidCallback execute, {
      String? label,
    }) => _CommandItem(
      icon: icon,
      label: label ?? shortcut.label,
      hint: shortcut.keys(platform),
      onExecute: execute,
      isShortcutHint: true,
    );

    final commands = <_CommandItem>[
      if (!compact || !touch)
        command(
          MonoShortcut.help,
          LucideIcons.keyboard,
          () => showMonoShortcuts(workspaceContext),
        ),
      for (final doc in state.documents.values)
        _CommandItem(
          icon: doc.icon.iconData,
          iconColor: doc.iconColor == NoteIconColor.terracotta
              ? null
              : doc.iconColor,
          label: '打开页面：${doc.title}',
          hint: doc.badge,
          onExecute: () => controller.openPage(doc.id),
        ),
      command(
        MonoShortcut.newNote,
        LucideIcons.plus,
        () => controller.createPage(),
        label: '新建空白笔记页面',
      ),
      command(
        MonoShortcut.openMarkdown,
        LucideIcons.folderOpen,
        () => files.open(workspaceContext),
      ),
      command(
        MonoShortcut.saveMarkdown,
        LucideIcons.save,
        () => files.save(workspaceContext),
      ),
      if (!kIsWeb)
        command(
          MonoShortcut.saveMarkdownAs,
          LucideIcons.fileDown,
          () => files.save(workspaceContext, saveAs: true),
        ),
      command(
        MonoShortcut.exportPng,
        LucideIcons.image,
        () => exports.export(workspaceContext, NoteExportFormat.png),
      ),
      command(
        MonoShortcut.exportPdf,
        LucideIcons.fileText,
        () => exports.export(workspaceContext, NoteExportFormat.pdf),
      ),
      command(
        MonoShortcut.theme,
        t.isDark ? LucideIcons.sun : LucideIcons.moon,
        controller.toggleTheme,
        label: t.isDark ? '切换到晨曦素笺（浅色纸感）' : '切换到松烟夜读（暗色墨韵）',
      ),
      if (!compact)
        command(
          MonoShortcut.sidebar,
          LucideIcons.panelLeft,
          controller.toggleSidebar,
          label: state.isSidebarOpen ? '折叠左侧浮动磨砂栏' : '展开左侧浮动磨砂栏',
        ),
      command(
        MonoShortcut.outline,
        LucideIcons.alignLeft,
        controller.toggleInspector,
        label: state.isInspectorOpen ? '隐藏右侧文档大纲' : '显示右侧文档大纲',
      ),
      _CommandItem(
        icon: LucideIcons.database,
        label: '配置 Turso 云端数据库同步',
        hint: syncState.isConfigured ? '已接入' : '未配置',
        onExecute: () => showTursoSyncDialog(workspaceContext),
      ),
      if (syncState.isConfigured) ...[
        _CommandItem(
          icon: LucideIcons.upload,
          label: '立即上传当前工作区到 Turso 云端',
          hint: 'Push',
          onExecute: () async {
            final messenger = ScaffoldMessenger.maybeOf(workspaceContext);
            try {
              final count = await syncController.pushNow();
              messenger?.showSnackBar(
                SnackBar(content: Text('已将 $count 篇笔记同步到 Turso')),
              );
            } catch (error) {
              messenger?.showSnackBar(
                SnackBar(content: Text('Turso 上传失败：$error')),
              );
            }
          },
        ),
        _CommandItem(
          icon: LucideIcons.download,
          label: '从 Turso 云端拉取最新笔记',
          hint: 'Pull',
          onExecute: () async {
            final messenger = ScaffoldMessenger.maybeOf(workspaceContext);
            try {
              final count = await syncController.pullNow();
              messenger?.showSnackBar(
                SnackBar(
                  content: Text(
                    count == null || count == 0
                        ? 'Turso 云端暂无笔记'
                        : '已从 Turso 拉取 $count 篇笔记',
                  ),
                ),
              );
            } catch (error) {
              messenger?.showSnackBar(
                SnackBar(content: Text('Turso 拉取失败：$error')),
              );
            }
          },
        ),
      ],
    ];

    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? commands
        : commands.where((c) => c.label.toLowerCase().contains(q)).toList();

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: FrostedGlassSurface(
        borderRadius: t.windowRadius,
        strong: true,
        border: Border.all(color: t.borderStrong),
        shadows: [
          BoxShadow(
            color: t.floatShadowColor,
            blurRadius: 36,
            offset: const Offset(0, 16),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: t.borderSubtle)),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.search, size: 15, color: t.accentPrimary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      autofocus: true,
                      onChanged: (value) => setState(() => _query = value),
                      style: MonoNoteTypography.body(t)
                          .copyWith(color: t.inkPrimary, height: 1.3),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: '搜索页面、切换主题或执行命令…',
                        hintStyle: MonoNoteTypography.body(t)
                            .copyWith(color: t.inkMuted, height: 1.3),
                      ),
                    ),
                  ),
                  InkWell(
                    key: const ValueKey('command-palette-close'),
                    onTap: () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(5),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: t.inkMuted.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: t.borderSubtle),
                      ),
                      child: compact || touch
                          ? Icon(
                              LucideIcons.x,
                              size: 13,
                              color: t.inkSecondary,
                            )
                          : Text('ESC', style: MonoNoteTypography.micro(t)),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          '没有匹配的页面或命令',
                          style: MonoNoteTypography.cardExcerpt(t),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(6),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                          return _CommandRow(
                            item: item,
                            hideShortcutHint: compact,
                            onTap: () {
                              Navigator.of(context).pop();
                              item.onExecute();
                            },
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommandRow extends StatefulWidget {
  const _CommandRow({
    required this.item,
    required this.onTap,
    this.hideShortcutHint = false,
  });

  final _CommandItem item;
  final VoidCallback onTap;
  final bool hideShortcutHint;

  @override
  State<_CommandRow> createState() => _CommandRowState();
}

class _CommandRowState extends State<_CommandRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    final showHint =
        widget.item.hint.isNotEmpty &&
        (!widget.hideShortcutHint || !widget.item.isShortcutHint);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: _hovered ? t.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(t.pillRadius),
          ),
          child: Row(
            children: [
              Icon(
                widget.item.icon,
                size: 14,
                color: _hovered
                    ? t.accentPrimary
                    : (widget.item.iconColor?.resolveForBrightness(
                            t.brightness,
                          ) ??
                          t.inkSecondary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MonoNoteTypography.navLabel(
                    t,
                  ).copyWith(color: _hovered ? t.accentPrimary : t.inkPrimary),
                ),
              ),
              if (showHint) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: t.inkMuted.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: t.borderSubtle),
                  ),
                  child: Text(
                    widget.item.hint,
                    style: MonoNoteTypography.micro(t).copyWith(fontSize: 11),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
