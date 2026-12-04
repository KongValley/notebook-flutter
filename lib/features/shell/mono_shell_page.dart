import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/window_bootstrap.dart';
import '../../core/mononote_shortcuts.dart';
import '../../core/widgets/frosted_glass_surface.dart';
import '../../core/widgets/shortcuts_dialog.dart';
import '../command_palette/widgets/command_palette_dialog.dart';
import '../editor/widgets/paper_editor_canvas.dart';
import '../inspector/widgets/outline_inspector_drawer.dart';
import '../notes/data/markdown_files.dart';
import '../notes/data/note_exports.dart';
import '../notes/state/workspace_controller.dart';
import '../sidebar/widgets/floating_sidebar.dart';
import 'widgets/mono_titlebar.dart';

/// Top-level workspace shell for MonoNote across desktop, web, and Android.
class MonoShellPage extends ConsumerStatefulWidget {
  const MonoShellPage({super.key});

  @override
  ConsumerState<MonoShellPage> createState() => _MonoShellPageState();
}

class _MonoShellPageState extends ConsumerState<MonoShellPage> {
  bool _isDrawerOpen = false;

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(workspaceProvider.notifier);
    final files = ref.read(markdownFilesProvider);
    final exports = ref.read(noteExportsProvider);
    final platform = Theme.of(context).platform;
    final compact = MediaQuery.sizeOf(context).width < 760;
    final isInspectorOpen = ref.watch(
      workspaceProvider.select((state) => state.isInspectorOpen),
    );

    return desktopWindowFrame(
      PopScope(
        canPop: !isInspectorOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && isInspectorOpen) {
            controller.toggleInspector();
          }
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          drawerScrimColor: Colors.transparent,
          onDrawerChanged: (isOpened) {
            if (_isDrawerOpen != isOpened) {
              setState(() => _isDrawerOpen = isOpened);
            }
          },
          drawer: compact
              ? const Drawer(
                  width: 248,
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  child: SafeArea(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: FloatingSidebar(inDrawer: true),
                    ),
                  ),
                )
              : null,
          body: Builder(
            builder: (context) {
              void toggleSidebar() {
                if (compact) {
                  Scaffold.of(context).openDrawer();
                } else {
                  controller.toggleSidebar();
                }
              }

              final commands = <MonoShortcut, VoidCallback>{
                MonoShortcut.palette: () => showMonoCommandPalette(context),
                MonoShortcut.sidebar: toggleSidebar,
                MonoShortcut.newNote: () => controller.createPage(),
                MonoShortcut.theme: controller.toggleTheme,
                MonoShortcut.outline: controller.toggleInspector,
                MonoShortcut.previousTab: () => controller.cycleTab(-1),
                MonoShortcut.nextTab: () => controller.cycleTab(1),
                MonoShortcut.help: () => showMonoShortcuts(context),
                MonoShortcut.openMarkdown: () => files.open(context),
                MonoShortcut.saveMarkdown: () => files.save(context),
                MonoShortcut.saveMarkdownAs: () =>
                    files.save(context, saveAs: true),
                MonoShortcut.exportPng: () =>
                    exports.export(context, NoteExportFormat.png),
                MonoShortcut.exportPdf: () =>
                    exports.export(context, NoteExportFormat.pdf),
              };

              return CallbackShortcuts(
                bindings: {
                  for (final command in commands.entries)
                    if (command.key.available)
                      command.key.activator(platform): command.value,
                },
                child: FocusScope(
                  autofocus: true,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AmbientBackdrop(
                        child: SafeArea(
                          bottom: !compact,
                          child: Column(
                            children: [
                              MonoTitlebar(
                                onOpenDrawer: compact ? toggleSidebar : null,
                              ),
                              Expanded(
                                child: Padding(
                                  padding: compact
                                      ? const EdgeInsets.fromLTRB(6, 6, 6, 0)
                                      : const EdgeInsets.all(8),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (!compact) const FloatingSidebar(),
                                      Expanded(
                                        child: Stack(
                                          clipBehavior: Clip.hardEdge,
                                          children: [
                                            const Positioned.fill(
                                              child: PaperEditorCanvas(),
                                            ),
                                            Positioned.fill(
                                              child: FrostedScrim(
                                                key: const ValueKey(
                                                  'inspector-frosted-scrim',
                                                ),
                                                visible:
                                                    compact && isInspectorOpen,
                                                onTap:
                                                    controller.toggleInspector,
                                              ),
                                            ),
                                            const OutlineInspectorDrawer(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: FrostedScrim(
                          key: const ValueKey('drawer-frosted-scrim'),
                          visible: compact && _isDrawerOpen,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
