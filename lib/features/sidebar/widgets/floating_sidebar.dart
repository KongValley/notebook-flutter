import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/theme/mononote_tokens.dart';
import '../../../core/theme/mononote_typography.dart';
import '../../../core/widgets/frosted_glass_surface.dart';
import '../../notes/models/note_models.dart';
import '../../notes/presentation/note_dialogs.dart';
import '../../notes/presentation/turso_sync_dialog.dart';
import '../../notes/state/turso_sync_controller.dart';
import '../../notes/state/workspace_controller.dart';

/// Collapsible floating frosted glass sidebar hosting quick links, hierarchical
/// workspace tree, tags, and local-first storage status.
class FloatingSidebar extends ConsumerWidget {
  const FloatingSidebar({super.key, this.inDrawer = false});

  final bool inDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.monoTokens;
    final state = ref.watch(workspaceProvider);
    final syncState = ref.watch(tursoSyncProvider);
    final controller = ref.read(workspaceProvider.notifier);
    final isOpen = inDrawer || state.isSidebarOpen;
    final panelWidth = inDrawer ? 232.0 : 224.0;

    void closeMenu() {
      if (inDrawer) Scaffold.of(context).closeDrawer();
    }

    void openPage(String pageId) {
      controller.openPage(pageId);
      closeMenu();
    }

    Future<void> showPageActions(NoteDocument doc) async {
      final action = await showModalBottomSheet<String>(
        context: context,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(LucideIcons.pencil, size: 18),
                title: const Text('重命名笔记'),
                onTap: () => Navigator.of(sheetContext).pop('rename'),
              ),
              ListTile(
                leading: Icon(
                  doc.icon.iconData,
                  size: 18,
                  color: doc.iconColor.resolveForBrightness(t.brightness),
                ),
                title: const Text('更换页面图标与颜色'),
                onTap: () => Navigator.of(sheetContext).pop('icon'),
              ),
              ListTile(
                leading: const Icon(LucideIcons.filePlus, size: 18),
                title: const Text('新建子页面'),
                onTap: () => Navigator.of(sheetContext).pop('child'),
              ),
              if (state.documents.length > 1)
                ListTile(
                  leading: Icon(
                    LucideIcons.trash2,
                    size: 18,
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                  title: Text(
                    '删除页面',
                    style: TextStyle(
                      color: Theme.of(sheetContext).colorScheme.error,
                    ),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop('delete'),
                ),
            ],
          ),
        ),
      );
      if (!context.mounted || action == null) return;
      switch (action) {
        case 'rename':
          controller.openPage(doc.id);
          await showRenameNoteDialog(
            context,
            initialTitle: doc.title,
            onConfirm: (title) =>
                controller.updateDocumentTitle(title, pageId: doc.id),
          );
        case 'icon':
          controller.openPage(doc.id);
          await showNoteIconPickerDialog(
            context,
            currentIcon: doc.icon,
            currentColor: doc.iconColor,
            onSelect: (icon, color) => controller.updateDocumentIcon(
              icon,
              color: color,
              pageId: doc.id,
            ),
          );
        case 'child':
          controller.createPage(parentId: doc.id);
          closeMenu();
        case 'delete':
          controller.deletePage(doc.id);
      }
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      width: isOpen ? panelWidth : 0,
      margin: EdgeInsets.only(right: isOpen && !inDrawer ? 8 : 0),
      child: IgnorePointer(
        ignoring: !isOpen,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: panelWidth,
            maxWidth: panelWidth,
            child: FrostedGlassSurface(
              borderRadius: t.panelRadius,
              strong: inDrawer,
              border: inDrawer ? Border.all(color: t.borderStrong) : null,
              shadows: [
                BoxShadow(
                  color: inDrawer ? t.floatShadowColor : t.paperShadowColor,
                  blurRadius: inDrawer ? 28 : 18,
                  offset: Offset(inDrawer ? 4 : 0, inDrawer ? 8 : 6),
                ),
              ],
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: isOpen ? 1 : 0,
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      children: [
                        const _SectionHeader(label: '快捷入口'),
                        const SizedBox(height: 4),
                        for (final doc in state.quickLinkDocuments)
                          _SidebarPageTile(
                            doc: doc,
                            isActive: doc.id == state.activePageId,
                            hasChildren: false,
                            isExpanded: false,
                            indentLevel: 0,
                            compactTouch: inDrawer,
                            onTap: () => openPage(doc.id),
                            onLongPress: () => showPageActions(doc),
                          ),
                        const SizedBox(height: 14),
                        _SectionHeader(
                          label: '工作空间',
                          trailing: Tooltip(
                            message: '新建笔记页面',
                            child: InkWell(
                              onTap: () {
                                controller.createPage();
                                closeMenu();
                              },
                              borderRadius: BorderRadius.circular(5),
                              child: Padding(
                                padding: EdgeInsets.all(inDrawer ? 6 : 2),
                                child: Icon(
                                  LucideIcons.plus,
                                  size: inDrawer ? 16 : 13,
                                  color: t.inkMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final root in state.rootTreeDocuments)
                          ..._buildTreeBranch(
                            doc: root,
                            state: state,
                            controller: controller,
                            onOpenPage: openPage,
                            onLongPressPage: showPageActions,
                            indentLevel: 0,
                          ),
                        const SizedBox(height: 14),
                        const _SectionHeader(label: '标签集合'),
                        const SizedBox(height: 6),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Wrap(
                            spacing: 5,
                            runSpacing: 5,
                            children: [
                              for (final tag in state.allTags)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: t.inkMuted.withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: t.borderSubtle),
                                  ),
                                  child: Text(
                                    tag,
                                    style: MonoNoteTypography.micro(t)
                                        .copyWith(color: t.inkSecondary),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  _SidebarSyncFooter(syncState: syncState),
                ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTreeBranch({
    required NoteDocument doc,
    required WorkspaceState state,
    required WorkspaceController controller,
    required ValueChanged<String> onOpenPage,
    required ValueChanged<NoteDocument> onLongPressPage,
    required int indentLevel,
  }) {
    final hasChildren = doc.childrenIds.isNotEmpty;
    final isExpanded = state.expandedTreeIds.contains(doc.id);
    final items = <Widget>[
      _SidebarPageTile(
        doc: doc,
        isActive: doc.id == state.activePageId,
        hasChildren: hasChildren,
        isExpanded: isExpanded,
        indentLevel: indentLevel,
        compactTouch: inDrawer,
        onTap: () => onOpenPage(doc.id),
        onLongPress: () => onLongPressPage(doc),
        onToggleExpand: hasChildren
            ? () => controller.toggleTreeExpand(doc.id)
            : null,
      ),
    ];

    if (hasChildren && isExpanded) {
      for (final childId in doc.childrenIds) {
        final child = state.documents[childId];
        if (child != null) {
          items.addAll(
            _buildTreeBranch(
              doc: child,
              state: state,
              controller: controller,
              onOpenPage: onOpenPage,
              onLongPressPage: onLongPressPage,
              indentLevel: indentLevel + 1,
            ),
          );
        }
      }
    }
    return items;
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: MonoNoteTypography.micro(t)
                .copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.4),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _SidebarPageTile extends StatefulWidget {
  const _SidebarPageTile({
    required this.doc,
    required this.isActive,
    required this.hasChildren,
    required this.isExpanded,
    required this.indentLevel,
    required this.onTap,
    this.compactTouch = false,
    this.onLongPress,
    this.onToggleExpand,
  });

  final NoteDocument doc;
  final bool isActive;
  final bool hasChildren;
  final bool isExpanded;
  final int indentLevel;
  final bool compactTouch;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleExpand;

  @override
  State<_SidebarPageTile> createState() => _SidebarPageTileState();
}

class _SidebarPageTileState extends State<_SidebarPageTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    final bgColor = widget.isActive
        ? t.accentSoft
        : (_hovered ? t.inkMuted.withValues(alpha: 0.10) : Colors.transparent);
    final fgColor = widget.isActive
        ? t.accentPrimary
        : (_hovered ? t.inkPrimary : t.inkSecondary);
    final verticalPad = widget.compactTouch ? 8.5 : 6.0;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          margin: const EdgeInsets.only(bottom: 2),
          padding: EdgeInsets.only(
            left: 8.0 + widget.indentLevel * 16.0,
            right: 8,
            top: verticalPad,
            bottom: verticalPad,
          ),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(t.pillRadius),
          ),
          child: Row(
            children: [
              if (widget.hasChildren)
                GestureDetector(
                  onTap: widget.onToggleExpand,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      0,
                      widget.compactTouch ? 3 : 0,
                      widget.compactTouch ? 7 : 4,
                      widget.compactTouch ? 3 : 0,
                    ),
                    child: Icon(
                      widget.isExpanded
                          ? LucideIcons.chevronDown
                          : LucideIcons.chevronRight,
                      size: widget.compactTouch ? 14 : 12,
                      color: fgColor.withValues(alpha: 0.75),
                    ),
                  ),
                ),
              Icon(
                widget.doc.icon.iconData,
                size: widget.compactTouch ? 15 : 13.5,
                color: widget.doc.iconColor == NoteIconColor.terracotta
                    ? fgColor
                    : widget.doc.iconColor.resolveForBrightness(t.brightness),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MonoNoteTypography.navLabel(t).copyWith(
                    color: fgColor,
                    fontSize: widget.indentLevel > 0 ? 12 : 13,
                    fontWeight: widget.isActive
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
              ),
              if (widget.doc.quickCount != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${widget.doc.quickCount}',
                    style: MonoNoteTypography.micro(t).copyWith(
                      color: t.accentPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarSyncFooter extends StatelessWidget {
  const _SidebarSyncFooter({required this.syncState});

  final TursoSyncState syncState;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    final dotColor = switch (syncState.phase) {
      TursoSyncPhase.synced || TursoSyncPhase.idle => t.sage,
      TursoSyncPhase.syncing => t.accentPrimary,
      TursoSyncPhase.error => Theme.of(context).colorScheme.error,
      TursoSyncPhase.unconfigured => t.sage,
    };
    final label = switch (syncState.phase) {
      TursoSyncPhase.syncing => '正在同步…',
      TursoSyncPhase.synced => 'Turso 已同步',
      TursoSyncPhase.idle => 'Turso 已接入',
      TursoSyncPhase.error => 'Turso 同步失败',
      TursoSyncPhase.unconfigured => kIsWeb ? '本地缓存' : '本地工作区',
    };

    return Tooltip(
      message: '点击配置 Turso 云端数据库同步',
      child: InkWell(
        key: const ValueKey('turso-sync-trigger'),
        onTap: () => showTursoSyncDialog(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: t.borderSubtle)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MonoNoteTypography.micro(t),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    LucideIcons.cloud,
                    size: 12,
                    color: syncState.isConfigured ? t.sage : t.inkMuted,
                  ),
                  const SizedBox(width: 4),
                  Text('v1.3.1', style: MonoNoteTypography.micro(t)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
