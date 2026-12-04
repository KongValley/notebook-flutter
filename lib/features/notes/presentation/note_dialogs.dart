import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/theme/mononote_tokens.dart';
import '../../../core/theme/mononote_typography.dart';
import '../models/note_models.dart';

/// Prompts the user to rename a note document.
Future<void> showRenameNoteDialog(
  BuildContext context, {
  required String initialTitle,
  required ValueChanged<String> onConfirm,
}) async {
  final confirmed = await showDialog<String>(
    context: context,
    builder: (_) => _RenameNoteDialog(initialTitle: initialTitle),
  );
  final trimmed = confirmed?.trim();
  if (trimmed != null && trimmed.isNotEmpty) {
    onConfirm(trimmed);
  }
}

/// Prompts the user to customize a page's icon and tint color from MonoNote's curated set.
Future<void> showNoteIconPickerDialog(
  BuildContext context, {
  required NoteIconKind currentIcon,
  required NoteIconColor currentColor,
  required void Function(NoteIconKind icon, NoteIconColor color) onSelect,
}) async {
  var selectedIcon = currentIcon;
  var selectedColor = currentColor;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final t = dialogContext.monoTokens;
        final activeColor = selectedColor.resolveForBrightness(t.brightness);
        final softColor = selectedColor.softForBrightness(t.brightness);

        void applySelection({NoteIconKind? icon, NoteIconColor? color}) {
          final nextIcon = icon ?? selectedIcon;
          final nextColor = color ?? selectedColor;
          if (nextIcon == selectedIcon && nextColor == selectedColor) return;
          setDialogState(() {
            selectedIcon = nextIcon;
            selectedColor = nextColor;
          });
          onSelect(nextIcon, nextColor);
        }

        return Dialog(
          backgroundColor: t.surfacePaper,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(t.windowRadius),
            side: BorderSide(color: t.borderStrong),
          ),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 348),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: softColor,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: activeColor.withValues(alpha: 0.24),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          selectedIcon.iconData,
                          size: 15,
                          color: activeColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '选择页面图标',
                          style: MonoNoteTypography.cardTitle(t),
                        ),
                      ),
                      InkWell(
                        key: const ValueKey('icon-picker-done'),
                        onTap: () => Navigator.of(dialogContext).pop(),
                        borderRadius: BorderRadius.circular(999),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: softColor,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: activeColor.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            '完成',
                            style: MonoNoteTypography.micro(t).copyWith(
                              color: activeColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: _IconPickerGrid(
                          selectedIcon: selectedIcon,
                          activeColor: activeColor,
                          softColor: softColor,
                          onTap: (kind) => applySelection(icon: kind),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _ColorPickerRail(
                        selectedColor: selectedColor,
                        onSelect: (color) => applySelection(color: color),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _IconPickerGrid extends StatelessWidget {
  const _IconPickerGrid({
    required this.selectedIcon,
    required this.activeColor,
    required this.softColor,
    required this.onTap,
  });

  final NoteIconKind selectedIcon;
  final Color activeColor;
  final Color softColor;
  final ValueChanged<NoteIconKind> onTap;

  static const int _columns = 4;

  @override
  Widget build(BuildContext context) {
    final icons = NoteIconKind.values;
    final rowCount = (icons.length / _columns).ceil();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row < rowCount; row++) ...[
          if (row > 0) const SizedBox(height: 6),
          Row(
            children: [
              for (var col = 0; col < _columns; col++) ...[
                if (col > 0) const SizedBox(width: 6),
                Expanded(
                  child: row * _columns + col < icons.length
                      ? _IconPickerTile(
                          kind: icons[row * _columns + col],
                          selected: icons[row * _columns + col] == selectedIcon,
                          activeColor: activeColor,
                          softColor: softColor,
                          onTap: () => onTap(icons[row * _columns + col]),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _ColorPickerRail extends StatelessWidget {
  const _ColorPickerRail({required this.selectedColor, required this.onSelect});

  final NoteIconColor selectedColor;
  final ValueChanged<NoteIconColor> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    return Container(
      width: 40,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
      decoration: BoxDecoration(
        color: t.surfaceCard,
        borderRadius: BorderRadius.circular(t.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < NoteIconColor.values.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _ColorSwatchButton(
              colorOption: NoteIconColor.values[i],
              selected: NoteIconColor.values[i] == selectedColor,
              onTap: () => onSelect(NoteIconColor.values[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    required this.colorOption,
    required this.selected,
    required this.onTap,
  });

  final NoteIconColor colorOption;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    final swatchColor = colorOption.resolveForBrightness(t.brightness);
    return Tooltip(
      message: colorOption.label,
      child: Semantics(
        label: colorOption.label,
        selected: selected,
        button: true,
        child: InkWell(
          key: ValueKey('icon-color-${colorOption.name}'),
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 28,
            height: 28,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: selected ? 26 : 20,
                height: selected ? 26 : 20,
                padding: EdgeInsets.all(selected ? 2.5 : 0),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? swatchColor : t.borderStrong,
                    width: selected ? 1.8 : 1,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: swatchColor,
                    shape: BoxShape.circle,
                  ),
                  child: selected
                      ? Center(
                          child: Icon(
                            LucideIcons.check,
                            size: 11,
                            color: t.surfacePaper.withValues(alpha: 1),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IconPickerTile extends StatelessWidget {
  const _IconPickerTile({
    required this.kind,
    required this.selected,
    required this.activeColor,
    required this.softColor,
    required this.onTap,
  });

  final NoteIconKind kind;
  final bool selected;
  final Color activeColor;
  final Color softColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.monoTokens;
    return InkWell(
      key: ValueKey('icon-option-${kind.name}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(t.pillRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          color: selected ? softColor : t.surfaceCard,
          borderRadius: BorderRadius.circular(t.pillRadius),
          border: Border.all(
            color: selected ? activeColor : t.borderSubtle,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              kind.iconData,
              size: 18,
              color: selected ? activeColor : t.inkPrimary,
            ),
            const SizedBox(height: 4),
            Text(
              kind.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MonoNoteTypography.micro(t).copyWith(
                fontSize: 10.5,
                color: selected ? activeColor : t.inkSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RenameNoteDialog extends StatefulWidget {
  const _RenameNoteDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_RenameNoteDialog> createState() => _RenameNoteDialogState();
}

class _RenameNoteDialogState extends State<_RenameNoteDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名笔记'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(
          hintText: '输入笔记标题…',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
