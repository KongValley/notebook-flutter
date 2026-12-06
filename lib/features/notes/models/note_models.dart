import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'note_text.dart';

/// Semantic icon keys mapped cleanly to Lucide vector icons.
enum NoteIconKind {
  book('书籍', LucideIcons.bookOpen),
  palette('画板', LucideIcons.palette),
  bolt('灵感', LucideIcons.zap),
  layers('架构', LucideIcons.layers),
  sun('随记', LucideIcons.sun),
  inbox('收件箱', LucideIcons.inbox),
  file('文档', LucideIcons.fileText),
  notebook('笔记', LucideIcons.notebookPen),
  feather('写作', LucideIcons.feather),
  lightbulb('想法', LucideIcons.lightbulb),
  sparkles('精选', LucideIcons.sparkles),
  bookmark('书签', LucideIcons.bookmark),
  star('星标', LucideIcons.star),
  heart('收藏', LucideIcons.heart),
  listTodo('清单', LucideIcons.listTodo),
  calendar('日程', LucideIcons.calendar),
  folder('文件夹', LucideIcons.folder),
  code('代码', LucideIcons.code),
  coffee('日常', LucideIcons.coffee),
  rocket('计划', LucideIcons.rocket);

  const NoteIconKind(this.label, this.iconData);

  final String label;
  final IconData iconData;
}

/// Curated stationery ink colors for page icons across light and dark themes.
enum NoteIconColor {
  terracotta('陶土橙', Color(0xFFC26D4A), Color(0xFFD98A68)),
  amber('琥珀金', Color(0xFFB87624), Color(0xFFE0A44B)),
  sage('苔藓绿', Color(0xFF4B7562), Color(0xFF78A890)),
  teal('青黛青', Color(0xFF34747A), Color(0xFF66B2B8)),
  slate('松烟蓝', Color(0xFF4F6882), Color(0xFF83A0BE)),
  plum('藤萝紫', Color(0xFF7C5682), Color(0xFFB88DC0)),
  rose('胭脂红', Color(0xFFB55062), Color(0xFFE07D8F)),
  graphite('墨石灰', Color(0xFF5A524B), Color(0xFFA69D92));

  const NoteIconColor(this.label, this.lightColor, this.darkColor);

  final String label;
  final Color lightColor;
  final Color darkColor;

  /// Resolves the crisp foreground tint matching the active theme brightness.
  Color resolveForBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : lightColor;

  /// Resolves the subtle container fill matching MonoNote's icon badge surface.
  Color softForBrightness(Brightness brightness) =>
      resolveForBrightness(brightness).withValues(
        alpha: brightness == Brightness.dark ? 0.18 : 0.13,
      );
}

NoteIconColor? _parseIconColor(Object? raw) {
  if (raw is! String) return null;
  for (final color in NoteIconColor.values) {
    if (color.name == raw) return color;
  }
  return null;
}

/// Supported block types inside MonoNote's rich block document canvas.
enum NoteBlockType {
  paragraph,
  heading2,
  callout,
  todo,
  subpageCard,
  code,
  markdown,
}

/// Immutable representation of a single document block.
@immutable
class NoteBlock {
  const NoteBlock({
    required this.id,
    required this.type,
    String text = '',
    NoteText? content,
    this.checked = false,
    this.headingLevel = 2,
    this.codeInfo = '',
    this.originalMarkdown,
    this.targetPageId,
    this.targetTitle,
    this.targetExcerpt,
    this.targetIcon,
    this.targetIconColor,
  }) : _contents = (text, content);

  final String id;
  final NoteBlockType type;
  final (String, NoteText?) _contents;
  String get text => _contents.$2?.text ?? _contents.$1;
  NoteText get content => _contents.$2 ?? NoteText.plain(_contents.$1);
  final bool checked;
  final int headingLevel;
  final String codeInfo;
  final String? originalMarkdown;
  final String? targetPageId;
  final String? targetTitle;
  final String? targetExcerpt;
  final NoteIconKind? targetIcon;
  final NoteIconColor? targetIconColor;

  NoteBlock copyWith({
    String? id,
    NoteBlockType? type,
    NoteText? content,
    bool? checked,
    String? codeInfo,
    String? targetPageId,
    String? targetTitle,
    String? targetExcerpt,
    NoteIconKind? targetIcon,
    NoteIconColor? targetIconColor,
  }) {
    return NoteBlock(
      id: id ?? this.id,
      type: type ?? this.type,
      text: _contents.$1,
      content: content ?? _contents.$2,
      checked: checked ?? this.checked,
      headingLevel: headingLevel,
      codeInfo: codeInfo ?? this.codeInfo,
      originalMarkdown: content == null && checked == null && codeInfo == null
          ? originalMarkdown
          : null,
      targetPageId: targetPageId ?? this.targetPageId,
      targetTitle: targetTitle ?? this.targetTitle,
      targetExcerpt: targetExcerpt ?? this.targetExcerpt,
      targetIcon: targetIcon ?? this.targetIcon,
      targetIconColor: targetIconColor ?? this.targetIconColor,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'content': content.toJson(),
    if (checked) 'checked': true,
    if (headingLevel != 2) 'headingLevel': headingLevel,
    if (codeInfo.isNotEmpty) 'codeInfo': codeInfo,
    if (originalMarkdown != null) 'originalMarkdown': originalMarkdown,
    if (targetPageId != null) 'targetPageId': targetPageId,
    if (targetTitle != null) 'targetTitle': targetTitle,
    if (targetExcerpt != null) 'targetExcerpt': targetExcerpt,
    if (targetIcon != null) 'targetIcon': targetIcon!.name,
    if (targetIconColor != null) 'targetIconColor': targetIconColor!.name,
  };

  factory NoteBlock.fromJson(Map<String, Object?> json) {
    final typeName = json['type'] as String? ?? NoteBlockType.paragraph.name;
    final type = NoteBlockType.values.firstWhere(
      (value) => value.name == typeName,
      orElse: () => NoteBlockType.paragraph,
    );
    final iconName = json['targetIcon'] as String?;
    final targetIcon = iconName == null
        ? null
        : NoteIconKind.values.cast<NoteIconKind?>().firstWhere(
            (value) => value?.name == iconName,
            orElse: () => null,
          );
    final targetIconColor = _parseIconColor(json['targetIconColor']);
    final rawContent = json['content'];
    final content = rawContent is Map<String, Object?>
        ? NoteText.fromJson(rawContent)
        : NoteText.plain(json['text'] as String? ?? '');
    return NoteBlock(
      id: json['id'] as String? ?? '',
      type: type,
      content: content,
      checked: json['checked'] as bool? ?? false,
      headingLevel: json['headingLevel'] as int? ?? 2,
      codeInfo: json['codeInfo'] as String? ?? '',
      originalMarkdown: json['originalMarkdown'] as String?,
      targetPageId: json['targetPageId'] as String?,
      targetTitle: json['targetTitle'] as String?,
      targetExcerpt: json['targetExcerpt'] as String?,
      targetIcon: targetIcon,
      targetIconColor: targetIconColor,
    );
  }
}

@immutable
class MarkdownSource {
  const MarkdownSource({
    required this.path,
    required this.source,
    required this.savedBlocks,
    this.displayName,
  });

  final String path;
  final String source;
  final List<NoteBlock> savedBlocks;
  final String? displayName;

  String get fileName => displayName ?? path;

  Map<String, Object?> toJson({required bool hasDirtyChanges}) => {
    'path': path,
    'source': source,
    if (displayName != null) 'displayName': displayName,
    if (hasDirtyChanges)
      'savedBlocks': [for (final block in savedBlocks) block.toJson()],
  };

  factory MarkdownSource.fromJson(
    Map<String, Object?> json, {
    required List<NoteBlock> currentBlocks,
  }) {
    final rawSaved = json['savedBlocks'] as List<Object?>?;
    final savedBlocks = rawSaved == null
        ? currentBlocks
        : List<NoteBlock>.unmodifiable([
            for (final item in rawSaved.whereType<Map<String, Object?>>())
              NoteBlock.fromJson(item),
          ]);
    return MarkdownSource(
      path: json['path'] as String? ?? '',
      source: json['source'] as String? ?? '',
      savedBlocks: savedBlocks,
      displayName: json['displayName'] as String?,
    );
  }
}

/// Immutable representation of a hierarchical note page.
@immutable
class NoteDocument {
  const NoteDocument({
    required this.id,
    required this.title,
    required this.badge,
    required this.icon,
    this.iconColor = NoteIconColor.terracotta,
    required this.tags,
    required this.updatedLabel,
    required this.blocks,
    this.parentId,
    this.childrenIds = const [],
    this.isQuickLink = false,
    this.quickCount,
    this.markdownSource,
    this.updatedAt = 0,
  });

  final String id;
  final String? parentId;
  final String title;
  final String badge;
  final NoteIconKind icon;
  final NoteIconColor iconColor;
  final List<String> tags;
  final String updatedLabel;
  final List<NoteBlock> blocks;
  final List<String> childrenIds;
  final bool isQuickLink;
  final int? quickCount;
  final MarkdownSource? markdownSource;
  final int updatedAt;
  bool get hasMarkdownChanges =>
      markdownSource != null && !identical(markdownSource!.savedBlocks, blocks);

  /// Dynamically derives the heading outline from the document's H2 blocks.
  List<String> get outline {
    final headings = blocks
        .where(
          (b) => b.type == NoteBlockType.heading2 && b.text.trim().isNotEmpty,
        )
        .map((b) => b.text.trim())
        .toList();
    return headings.isEmpty ? [title] : headings;
  }

  /// Estimates character count for the document status strip.
  int get wordCount {
    var total = title.length;
    for (final block in blocks) {
      total += block.text.length + (block.targetTitle?.length ?? 0);
    }
    return total;
  }

  NoteDocument copyWith({
    String? id,
    String? parentId,
    String? title,
    String? badge,
    NoteIconKind? icon,
    NoteIconColor? iconColor,
    List<String>? tags,
    String? updatedLabel,
    List<NoteBlock>? blocks,
    List<String>? childrenIds,
    bool? isQuickLink,
    int? quickCount,
    MarkdownSource? markdownSource,
    int? updatedAt,
  }) {
    return NoteDocument(
      id: id ?? this.id,
      parentId: parentId ?? this.parentId,
      title: title ?? this.title,
      badge: badge ?? this.badge,
      icon: icon ?? this.icon,
      iconColor: iconColor ?? this.iconColor,
      tags: tags ?? this.tags,
      updatedLabel: updatedLabel ?? this.updatedLabel,
      blocks: blocks ?? this.blocks,
      childrenIds: childrenIds ?? this.childrenIds,
      isQuickLink: isQuickLink ?? this.isQuickLink,
      quickCount: quickCount ?? this.quickCount,
      markdownSource: markdownSource ?? this.markdownSource,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    if (parentId != null) 'parentId': parentId,
    'title': title,
    'badge': badge,
    'icon': icon.name,
    if (iconColor != NoteIconColor.terracotta) 'iconColor': iconColor.name,
    'tags': tags,
    'updatedLabel': updatedLabel,
    'blocks': [for (final block in blocks) block.toJson()],
    if (childrenIds.isNotEmpty) 'childrenIds': childrenIds,
    if (isQuickLink) 'isQuickLink': true,
    if (quickCount != null) 'quickCount': quickCount,
    if (updatedAt > 0) 'updatedAt': updatedAt,
    if (markdownSource != null)
      'markdownSource': markdownSource!.toJson(
        hasDirtyChanges: hasMarkdownChanges,
      ),
  };

  factory NoteDocument.fromJson(Map<String, Object?> json) {
    final iconName = json['icon'] as String? ?? NoteIconKind.file.name;
    final icon = NoteIconKind.values.firstWhere(
      (value) => value.name == iconName,
      orElse: () => NoteIconKind.file,
    );
    final rawBlocks = json['blocks'] as List<Object?>? ?? const [];
    final blocks = List<NoteBlock>.unmodifiable([
      for (final item in rawBlocks.whereType<Map<String, Object?>>())
        NoteBlock.fromJson(item),
    ]);
    final rawSource = json['markdownSource'];
    return NoteDocument(
      id: json['id'] as String? ?? '',
      parentId: json['parentId'] as String?,
      title: json['title'] as String? ?? '未命名笔记',
      badge: json['badge'] as String? ?? '笔记',
      icon: icon,
      iconColor: _parseIconColor(json['iconColor']) ?? NoteIconColor.terracotta,
      tags: [
        for (final tag in (json['tags'] as List<Object?>? ?? const []))
          if (tag is String) tag,
      ],
      updatedLabel: json['updatedLabel'] as String? ?? '',
      blocks: blocks,
      childrenIds: [
        for (final childId
            in (json['childrenIds'] as List<Object?>? ?? const []))
          if (childId is String) childId,
      ],
      isQuickLink: json['isQuickLink'] as bool? ?? false,
      quickCount: (json['quickCount'] as num?)?.toInt(),
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      markdownSource: rawSource is Map<String, Object?>
          ? MarkdownSource.fromJson(rawSource, currentBlocks: blocks)
          : null,
    );
  }
}

/// Seeds MonoNote with high-aesthetic starter pages showcasing every block type.
Map<String, NoteDocument> seedMonoNoteDocuments() {
  return <String, NoteDocument>{
    'vision': const NoteDocument(
      id: 'vision',
      title: 'MonoNote 产品构想',
      badge: '核心设计文档',
      icon: NoteIconKind.book,
      tags: ['#桌面美学', '#Flutter'],
      updatedLabel: '更新于 刚刚',
      childrenIds: ['tokens', 'blocks'],
      blocks: [
        NoteBlock(
          id: 'v-callout',
          type: NoteBlockType.callout,
          text: '暖调纸感 × 轻透磨砂：让侧栏与顶栏如薄雾般轻盈退后，让文字与卡片在温润的米白纸张上自然浮现。',
        ),
        NoteBlock(
          id: 'v-h1',
          type: NoteBlockType.heading2,
          text: '嵌套子页面卡片（点击卡片可跳转）',
        ),
        NoteBlock(
          id: 'v-card-1',
          type: NoteBlockType.subpageCard,
          targetPageId: 'tokens',
          targetTitle: '毛玻璃与纸感规范',
          targetExcerpt: '晨曦米白与松烟炭墨 Token、Blur 24px 参数、同心圆角计算…',
          targetIcon: NoteIconKind.palette,
        ),
        NoteBlock(
          id: 'v-card-2',
          type: NoteBlockType.subpageCard,
          targetPageId: 'blocks',
          targetTitle: '块级交互与快捷键',
          targetExcerpt: '斜杠命令 /、悬浮文本工具岛、无边框窗口拖拽与键盘流…',
          targetIcon: NoteIconKind.bolt,
        ),
        NoteBlock(
          id: 'v-h2',
          type: NoteBlockType.heading2,
          text: '桌面端体验验收清单（可点击勾选）',
        ),
        NoteBlock(
          id: 'v-t1',
          type: NoteBlockType.todo,
          checked: true,
          text: '无边框一体化顶栏 + 跨平台 Win11/macOS 窗口控制',
        ),
        NoteBlock(
          id: 'v-t2',
          type: NoteBlockType.todo,
          checked: true,
          text: '可折叠磨砂浮动侧栏与全局搜索胶囊（Ctrl+K）',
        ),
        NoteBlock(
          id: 'v-t3',
          type: NoteBlockType.todo,
          checked: false,
          text: '扩展 Drift 本地数据库索引与 Markdown 双向导出',
        ),
      ],
    ),
    'tokens': const NoteDocument(
      id: 'tokens',
      parentId: 'vision',
      title: '毛玻璃与纸感规范',
      badge: 'Design Token',
      icon: NoteIconKind.palette,
      tags: ['#设计系统', '#色彩材质'],
      updatedLabel: '更新于 5 分钟前',
      blocks: [
        NoteBlock(
          id: 't-p1',
          type: NoteBlockType.paragraph,
          text: '纸张画布采用 #FCFBF8（光感护眼米白）与 #1C1917（松烟暖墨），彻底告别刺眼的纯白与冰冷的纯黑。',
        ),
        NoteBlock(
          id: 't-h1',
          type: NoteBlockType.heading2,
          text: 'Flutter 材质 Token 示例',
        ),
        NoteBlock(
          id: 't-code',
          type: NoteBlockType.code,
          text:
              '// MonoNoteThemeTokens (ThemeExtension)\n'
              'surfacePaper: Color(0xF5FCFBF8),\n'
              'glassChrome:  Color(0xA8F8F5EF), // blur sigma 24\n'
              'accentPrimary: Color(0xFFC26D4A), // 陶釉赤铜\n'
              'panelRadius:  12.0, // outer(20) - padding(8)',
        ),
        NoteBlock(
          id: 't-callout',
          type: NoteBlockType.callout,
          text: '高光描边细节：毛玻璃面板顶部附加 1px 半透明白色内高光，模拟真实玻璃斜切边缘的微弱反光。',
        ),
      ],
    ),
    'blocks': const NoteDocument(
      id: 'blocks',
      parentId: 'vision',
      title: '块级交互与快捷键',
      badge: '交互规范',
      icon: NoteIconKind.bolt,
      tags: ['#编辑器', '#效率流'],
      updatedLabel: '更新于 12 分钟前',
      blocks: [
        NoteBlock(
          id: 'b-p1',
          type: NoteBlockType.paragraph,
          text: '每个段落、待办或子页面都是独立可编辑的 BlockNode。你可以直接在下方输入框试着输入 / 或点击「+ 插入块」体验。',
        ),
        NoteBlock(id: 'b-h1', type: NoteBlockType.heading2, text: '核心桌面快捷键矩阵'),
        NoteBlock(
          id: 'b-t1',
          type: NoteBlockType.todo,
          checked: true,
          text: 'Ctrl / Cmd + K：呼出磨砂全局命令面板',
        ),
        NoteBlock(
          id: 'b-t2',
          type: NoteBlockType.todo,
          checked: true,
          text: 'Ctrl / Cmd + \\：平滑折叠或展开左侧浮动栏',
        ),
        NoteBlock(
          id: 'b-t3',
          type: NoteBlockType.todo,
          checked: false,
          text: 'Ctrl / Cmd + N：快速新建空白笔记页面',
        ),
      ],
    ),
    'flutter': const NoteDocument(
      id: 'flutter',
      title: 'Flutter 桌面架构',
      badge: '技术蓝图',
      icon: NoteIconKind.layers,
      tags: ['#Flutter', '#桌面端'],
      updatedLabel: '更新于 20 分钟前',
      blocks: [
        NoteBlock(
          id: 'f-callout',
          type: NoteBlockType.callout,
          text: '当前工程已集成 window_manager 0.6.0（无边框控制）、flutter_riverpod 3.5.0（状态管理）与 lucide_icons_flutter。',
        ),
        NoteBlock(id: 'f-h1', type: NoteBlockType.heading2, text: '性能与重绘控制原则'),
        NoteBlock(
          id: 'f-p1',
          type: NoteBlockType.paragraph,
          text: '对侧栏与顶栏容器整体使用一次 BackdropFilter 并包裹 RepaintBoundary，避免列表项逐条模糊导致桌面端高刷屏掉帧。',
        ),
      ],
    ),
    'daily': const NoteDocument(
      id: 'daily',
      title: '今日随记 · 11月25日',
      badge: 'Daily Note',
      icon: NoteIconKind.sun,
      tags: ['#每日记录'],
      updatedLabel: '今天 11:25',
      isQuickLink: true,
      blocks: [
        NoteBlock(id: 'd-h1', type: NoteBlockType.heading2, text: '今日记录'),
        NoteBlock(
          id: 'd-p1',
          type: NoteBlockType.paragraph,
          text: '确定 MonoNote 作为产品名称，结合暖调纸感与轻透磨砂材质，完成 Flutter 桌面端主框架落地。',
        ),
      ],
    ),
    'inbox': const NoteDocument(
      id: 'inbox',
      title: '灵感收件箱',
      badge: '待整理',
      icon: NoteIconKind.inbox,
      tags: ['#碎片收集'],
      updatedLabel: '今天 10:40',
      isQuickLink: true,
      quickCount: 3,
      blocks: [
        NoteBlock(id: 'i-h1', type: NoteBlockType.heading2, text: '待整理想法'),
        NoteBlock(
          id: 'i-t1',
          type: NoteBlockType.todo,
          checked: false,
          text: '为嵌套子页面卡片加入封面色条与拖拽排序支持',
        ),
        NoteBlock(
          id: 'i-t2',
          type: NoteBlockType.todo,
          checked: false,
          text: '增加本地 .md 文件夹双向监听与即时保存指示',
        ),
      ],
    ),
  };
}

/// Computes a deterministic cross-platform content hash for [doc], ignoring
/// volatile UI strings (`updatedLabel`) and `updatedAt`.
String stableNoteSyncHash(NoteDocument doc) {
  final canonical = <String, Object?>{
    'id': doc.id,
    'parentId': doc.parentId,
    'title': doc.title,
    'badge': doc.badge,
    'icon': doc.icon.name,
    'iconColor': doc.iconColor.name,
    'tags': doc.tags,
    'blocks': [for (final block in doc.blocks) block.toJson()],
    'childrenIds': doc.childrenIds,
    'isQuickLink': doc.isQuickLink,
    'quickCount': doc.quickCount,
    if (doc.markdownSource != null)
      'markdownSource': doc.markdownSource!.toJson(
        hasDirtyChanges: doc.hasMarkdownChanges,
      ),
  };
  final bytes = utf8.encode(jsonEncode(canonical));
  var h1 = 0x811c9dc5;
  var h2 = 0x9e3779b9;
  for (final byte in bytes) {
    h1 ^= byte;
    h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
    h2 = ((h2 + byte) * 0x85ebca6b) & 0xFFFFFFFF;
  }
  return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
}

final Map<String, String> seedNoteSyncHashes = Map<String, String>.unmodifiable({
  for (final entry in seedMonoNoteDocuments().entries)
    entry.key: stableNoteSyncHash(entry.value),
});
