import 'package:flutter/painting.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/powershell.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/re_highlight.dart';

import '../../../core/theme/mononote_tokens.dart';

final _languages = <String, ({String label, Mode grammar})>{
  'dart': (label: 'Dart', grammar: langDart),
  'javascript': (label: 'JavaScript', grammar: langJavascript),
  'typescript': (label: 'TypeScript', grammar: langTypescript),
  'python': (label: 'Python', grammar: langPython),
  'json': (label: 'JSON', grammar: langJson),
  'xml': (label: 'HTML / XML', grammar: langXml),
  'css': (label: 'CSS', grammar: langCss),
  'bash': (label: 'Shell / Bash', grammar: langBash),
  'powershell': (label: 'PowerShell', grammar: langPowershell),
  'sql': (label: 'SQL', grammar: langSql),
  'yaml': (label: 'YAML', grammar: langYaml),
  'c': (label: 'C', grammar: langC),
  'cpp': (label: 'C++', grammar: langCpp),
  'csharp': (label: 'C#', grammar: langCsharp),
  'go': (label: 'Go', grammar: langGo),
  'java': (label: 'Java', grammar: langJava),
  'kotlin': (label: 'Kotlin', grammar: langKotlin),
  'markdown': (label: 'Markdown', grammar: langMarkdown),
  'rust': (label: 'Rust', grammar: langRust),
};

final codeLanguageLabels = Map<String, String>.unmodifiable({
  'auto': '自动识别',
  'text': '纯文本',
  for (final language in _languages.entries) language.key: language.value.label,
});

final _highlighter = Highlight()
  ..registerLanguages(
    _languages.map((id, language) => MapEntry(id, language.grammar)),
  )
  ..registerAliases('shell', 'bash');
final _languageWord = RegExp(r'^\S+');

String codeLanguageId(String codeInfo) {
  final name = _languageWord.stringMatch(codeInfo.trimLeft())?.toLowerCase();
  final id = switch (name) {
    null || 'auto' => 'auto',
    'plain' || 'plaintext' || 'txt' => 'text',
    _ => name,
  };
  if (codeLanguageLabels.containsKey(id)) return id;
  final grammar = _highlighter.getLanguage(id);
  if (grammar == null) return id;
  return _languages.entries
      .firstWhere((entry) => identical(entry.value.grammar, grammar))
      .key;
}

enum CodeTone {
  keyword(0xFF71349A, 0xFFDBAEFF),
  name(0xFF205C93, 0xFF9DCAFF),
  string(0xFF2E6747, 0xFFA2DBA9),
  number(0xFF974323, 0xFFFFB18D),
  comment(0xFF52665D, 0xFF9AAE9E),
  property(0xFF0B646D, 0xFF89D6DD);

  const CodeTone(this.light, this.dark);

  final int light;
  final int dark;

  TextStyle style(MonoNoteThemeTokens tokens) =>
      TextStyle(color: Color(tokens.isDark ? dark : light));
}

typedef CodeRun = ({String text, CodeTone? tone});

List<CodeRun> highlightCode(String text, String codeInfo) {
  final plain = [(text: text, tone: null)];
  // Keep syntax parsing bounded while editing large pasted blocks.
  if (text.isEmpty || text.length > 50000) return plain;
  final language = codeLanguageId(codeInfo);
  final HighlightResult result;
  if (language == 'auto') {
    // Only inspect the first part of the block for detection. Some grammars
    // (such as Markdown) also match ordinary text, so leave them opt-in.
    const sampleLimit = 1500;
    var sample = text;
    if (text.length > sampleLimit) {
      sample = text.substring(0, sampleLimit);
      final lineBreak = sample.lastIndexOf('\n');
      if (lineBreak > 0) sample = sample.substring(0, lineBreak);
    }
    final detected = _highlighter.highlightAuto(sample, const [
      'dart',
      'json',
      'xml',
      'python',
      'javascript',
      'bash',
      'sql',
      'go',
      'rust',
    ]);
    if (detected.language == null) return plain;
    result = sample == text
        ? detected
        : _highlighter.highlight(code: text, language: detected.language!);
  } else if (_languages.containsKey(language)) {
    result = _highlighter.highlight(code: text, language: language);
  } else {
    return plain;
  }
  if (result.errorRaised != null || result.illegal) return plain;

  final renderer = _CodeRenderer();
  result.render(renderer);
  // EditableText uses the rendered spans for selection and caret positioning.
  if (renderer.runs.map((run) => run.text).join() != text) return plain;
  return renderer.runs;
}

class _CodeRenderer implements HighlightRenderer {
  final runs = <CodeRun>[];
  final _tones = <CodeTone?>[];

  @override
  void addText(String text) {
    final tone = switch ((_tones.last, text)) {
      (CodeTone.keyword, 'true' || 'false' || 'null') => CodeTone.number,
      (final tone, _) => tone,
    };
    runs.add((text: text, tone: tone));
  }

  @override
  void openNode(DataNode node) {
    final tone = switch (node.scope?.split('.').first) {
      'keyword' || 'meta' || 'selector-tag' => CodeTone.keyword,
      'built_in' || 'type' || 'title' || 'name' || 'section' => CodeTone.name,
      'string' || 'regexp' || 'quote' || 'addition' => CodeTone.string,
      'number' || 'literal' || 'symbol' || 'deletion' => CodeTone.number,
      'comment' || 'doctag' => CodeTone.comment,
      'attr' ||
      'attribute' ||
      'property' ||
      'variable' ||
      'params' ||
      'selector-class' ||
      'subst' => CodeTone.property,
      _ => _tones.lastOrNull,
    };
    _tones.add(tone);
  }

  @override
  void closeNode(DataNode node) {
    _tones.removeLast();
  }
}
