import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/theme/mononote_tokens.dart';
import '../../../core/theme/mononote_typography.dart';
import '../state/turso_sync_controller.dart';

/// Opens MonoNote's Turso / libSQL cloud synchronization configuration dialog.
Future<void> showTursoSyncDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _TursoSyncDialog(),
  );
}

class _TursoSyncDialog extends ConsumerStatefulWidget {
  const _TursoSyncDialog();

  @override
  ConsumerState<_TursoSyncDialog> createState() => _TursoSyncDialogState();
}

class _TursoSyncDialogState extends ConsumerState<_TursoSyncDialog> {
  late final TextEditingController _urlController;
  late final TextEditingController _tokenController;
  late bool _autoSync;
  bool _obscureToken = true;
  bool _busy = false;
  String? _feedback;
  bool _feedbackError = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(tursoSyncProvider).config;
    _urlController = TextEditingController(text: config.url);
    _tokenController = TextEditingController(text: config.token);
    _autoSync = config.autoSync;
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _runAction(Future<String> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
      _feedbackError = false;
    });
    try {
      final message = await action();
      if (!mounted) return;
      setState(() {
        _feedback = message;
        _feedbackError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _feedback = error.toString();
        _feedbackError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _formatStatus(TursoSyncState syncState) {
    return switch (syncState.phase) {
      TursoSyncPhase.unconfigured => '尚未配置 Auth Token（凭据仅存于当前设备本地）',
      TursoSyncPhase.idle => '已保存本地凭据 · 待同步',
      TursoSyncPhase.syncing => '正在与 Turso 云端同步…',
      TursoSyncPhase.synced => () {
        final count = syncState.cloudNoteCount;
        final time = syncState.lastSyncedAt;
        final clock = time == null
            ? ''
            : ' · ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
        return count == null ? 'Turso 已同步$clock' : 'Turso 已同步 · $count 篇笔记$clock';
      }(),
      TursoSyncPhase.error => syncState.errorMessage ?? 'Turso 同步出错',
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    final syncState = ref.watch(tursoSyncProvider);
    final controller = ref.read(tursoSyncProvider.notifier);

    final statusColor = switch (syncState.phase) {
      TursoSyncPhase.synced || TursoSyncPhase.idle => t.sage,
      TursoSyncPhase.syncing => t.accentPrimary,
      TursoSyncPhase.error => Theme.of(context).colorScheme.error,
      TursoSyncPhase.unconfigured => t.inkMuted,
    };

    return Dialog(
      backgroundColor: t.surfacePaper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.windowRadius),
        side: BorderSide(color: t.borderStrong),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: t.sageSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Icon(LucideIcons.database, size: 15, color: t.sage),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Turso 云端同步',
                      style: MonoNoteTypography.cardTitle(t),
                    ),
                  ),
                  InkWell(
                    key: const ValueKey('turso-dialog-close'),
                    onTap: () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(LucideIcons.x, size: 16, color: t.inkMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: t.surfaceCard,
                  borderRadius: BorderRadius.circular(t.pillRadius),
                  border: Border.all(color: t.borderSubtle),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _formatStatus(syncState),
                        style: MonoNoteTypography.micro(t).copyWith(
                          color: syncState.phase == TursoSyncPhase.error
                              ? Theme.of(context).colorScheme.error
                              : t.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('turso-url-field'),
                controller: _urlController,
                enabled: !_busy,
                style: MonoNoteTypography.navLabel(t),
                decoration: const InputDecoration(
                  labelText: '数据库地址（libsql:// 或 https://）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('turso-token-field'),
                controller: _tokenController,
                enabled: !_busy,
                obscureText: _obscureToken,
                style: MonoNoteTypography.navLabel(t),
                decoration: InputDecoration(
                  labelText: 'Auth Token（仅保存在本机设备）',
                  hintText: '输入 turso db tokens create 生成的 Token…',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: _obscureToken ? '显示 Token' : '隐藏 Token',
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                    icon: Icon(
                      _obscureToken ? LucideIcons.eye : LucideIcons.eyeOff,
                      size: 16,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              SwitchListTile.adaptive(
                value: _autoSync,
                onChanged: _busy ? null : (val) => setState(() => _autoSync = val),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '自动双向同步',
                  style: MonoNoteTypography.navLabel(t),
                ),
                subtitle: Text(
                  '按单篇增量合并，冲突时自动保留副本',
                  style: MonoNoteTypography.micro(t),
                ),
              ),
              if (syncState.hasConflicts) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: BorderRadius.circular(t.pillRadius),
                  ),
                  child: Text(
                    '已自动保留 ${syncState.lastConflictTitles.length} 份冲突副本：${syncState.lastConflictTitles.join("、")}',
                    style: MonoNoteTypography.micro(t).copyWith(
                      color: t.accentPrimary,
                    ),
                  ),
                ),
              ],
              if (_feedback != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: _feedbackError
                        ? Theme.of(context).colorScheme.errorContainer
                        : t.sageSoft,
                    borderRadius: BorderRadius.circular(t.pillRadius),
                  ),
                  child: Text(
                    _feedback!,
                    style: MonoNoteTypography.micro(t).copyWith(
                      color: _feedbackError
                          ? Theme.of(context).colorScheme.onErrorContainer
                          : t.sage,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (syncState.isConfigured) ...[
                    TextButton(
                      key: const ValueKey('turso-disconnect-btn'),
                      onPressed: _busy
                          ? null
                          : () => _runAction(() async {
                              await controller.disconnect();
                              _tokenController.clear();
                              return '已清除本机保存的 Turso Token';
                            }),
                      child: const Text('断开绑定'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('turso-pull-btn'),
                      onPressed: _busy
                          ? null
                          : () => _runAction(() async {
                              final n = await controller.pullNow();
                              final updatedState = ref.read(tursoSyncProvider);
                              if (updatedState.lastSyncSummary != null) {
                                return updatedState.lastSyncSummary!;
                              }
                              return n == null || n == 0
                                  ? '云端暂无笔记数据'
                                  : '已从 Turso 合并同步 $n 篇笔记';
                            }),
                      icon: const Icon(LucideIcons.download, size: 14),
                      label: const Text('从云端拉取'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('turso-push-btn'),
                      onPressed: _busy
                          ? null
                          : () => _runAction(() async {
                              final n = await controller.pushNow();
                              final updatedState = ref.read(tursoSyncProvider);
                              if (updatedState.lastSyncSummary != null) {
                                return updatedState.lastSyncSummary!;
                              }
                              return '已将当前 $n 篇笔记同步到 Turso';
                            }),
                      icon: const Icon(LucideIcons.upload, size: 14),
                      label: const Text('上传到云端'),
                    ),
                  ],
                  FilledButton.icon(
                    key: const ValueKey('turso-connect-btn'),
                    onPressed: _busy
                        ? null
                        : () => _runAction(
                            () => controller.connectAndSync(
                              url: _urlController.text,
                              token: _tokenController.text,
                              autoSync: _autoSync,
                            ),
                          ),
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(LucideIcons.refreshCw, size: 14),
                    label: Text(syncState.isConfigured ? '重新连接并同步' : '保存并连接'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
