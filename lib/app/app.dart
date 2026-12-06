import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/mononote_tokens.dart';
import '../core/theme/mononote_typography.dart';
import '../features/notes/state/turso_sync_controller.dart';
import '../features/notes/state/workspace_controller.dart';
import '../features/shell/mono_shell_page.dart';

/// Root application widget configuring MonoNote's dual warm-paper themes
/// and lifecycle persistence flush.
class MonoNoteApp extends ConsumerStatefulWidget {
  const MonoNoteApp({super.key});

  @override
  ConsumerState<MonoNoteApp> createState() => _MonoNoteAppState();
}

class _MonoNoteAppState extends ConsumerState<MonoNoteApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onInactive: _flushWorkspace,
      onPause: _flushWorkspace,
      onHide: _flushWorkspace,
      onDetach: _flushWorkspace,
    );
  }

  void _flushWorkspace() {
    unawaited(ref.read(workspaceProvider.notifier).flushSave());
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep Turso sync initialized even on compact layouts where FloatingSidebar stays inside a closed Drawer.
    ref.watch(tursoSyncProvider.select((state) => state.phase));
    final themeMode = ref.watch(
      workspaceProvider.select((state) => state.themeMode),
    );
    final isDark = themeMode == ThemeMode.dark;
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: MaterialApp(
        title: 'MonoNote',
        debugShowCheckedModeBanner: false,
        themeMode: themeMode,
        theme: MonoNoteTypography.buildTheme(MonoNoteThemeTokens.light),
        darkTheme: MonoNoteTypography.buildTheme(MonoNoteThemeTokens.dark),
        themeAnimationDuration: const Duration(milliseconds: 240),
        themeAnimationCurve: Curves.easeOutCubic,
        home: const MonoShellPage(),
      ),
    );
  }
}
