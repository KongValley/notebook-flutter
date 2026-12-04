import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import '../state/workspace_controller.dart';
import 'android_document_channel.dart';
import 'markdown_codec.dart';
import 'markdown_file_format.dart';

bool get usesCustomAndroidPicker => !kIsWeb && Platform.isAndroid;

Future<void> openMarkdownFromPlatform(
  WorkspaceController controller, {
  AndroidDocumentChannel androidChannel = const AndroidDocumentChannel(),
}) async {
  final picked = await androidChannel.openMarkdownDocument();
  if (picked == null) return;
  final existing = controller.documentForMarkdownPath(picked.uri);
  if (existing != null && existing.hasMarkdownChanges) {
    controller.openPage(existing.id);
    return;
  }
  final source = _decodePickedMarkdownBytes(picked.bytes);
  controller.openMarkdown(picked.uri, source, displayName: picked.name);
}

Future<void> openMarkdown(WorkspaceController controller, XFile picked) async {
  final file = File(path.normalize(path.absolute(picked.path)));
  final existing = controller.documentForMarkdownPath(file.path);
  if (existing != null && existing.hasMarkdownChanges) {
    controller.openPage(existing.id);
    return;
  }
  controller.openMarkdown(file.path, await _readFile(file));
}

Future<String?> saveMarkdown(
  WorkspaceState Function() read,
  WorkspaceController controller, {
  required bool saveAs,
  AndroidDocumentChannel androidChannel = const AndroidDocumentChannel(),
}) async {
  if (usesCustomAndroidPicker) {
    return _saveMarkdownAndroid(
      read,
      controller,
      saveAs: saveAs,
      androidChannel: androidChannel,
    );
  }

  final active = read().activeDocument;
  var filePath = saveAs ? null : active.markdownSource?.path;
  if (filePath == null) {
    final location = await getSaveLocation(
      acceptedTypeGroups: markdownFileTypes,
      suggestedName: markdownFileName(active.title),
    );
    if (location == null) return null;
    filePath = path.normalize(path.absolute(location.path));
    if (path.extension(filePath).isEmpty) {
      final withExtension = File('$filePath.md');
      if (await withExtension.exists()) {
        throw const FormatException('同名 .md 文件已存在，请在保存对话框中选择该文件。');
      }
      filePath = withExtension.path;
    }
  }
  final existing = controller.documentForMarkdownPath(filePath);
  if (existing != null && existing.id != active.id) {
    throw const FormatException('目标文件已在另一个标签页打开。');
  }
  final doc = read().documents[active.id]!;
  final file = File(filePath);
  final backing = doc.markdownSource;
  final expectedSource = backing != null && path.equals(backing.path, filePath)
      ? backing.source
      : null;
  if (expectedSource == null || doc.hasMarkdownChanges) {
    final encoded = MarkdownCodec().encode(doc);
    await _writeFile(file, encoded, expectedSource: expectedSource);
    controller.markMarkdownSaved(doc, filePath, encoded);
  } else {
    await _verifySource(file, expectedSource);
  }
  return path.basename(filePath);
}

Future<String?> _saveMarkdownAndroid(
  WorkspaceState Function() read,
  WorkspaceController controller, {
  required bool saveAs,
  required AndroidDocumentChannel androidChannel,
}) async {
  final active = read().activeDocument;
  final existingSource = active.markdownSource;
  final hasWritableUri =
      !saveAs &&
      existingSource != null &&
      existingSource.path.startsWith('content://');

  String targetUri;
  String displayName;
  String? expectedSource;

  if (hasWritableUri) {
    targetUri = existingSource.path;
    displayName = existingSource.fileName;
    expectedSource = existingSource.source;
  } else {
    final picked = await androidChannel.pickSaveDocument(
      suggestedName: markdownFileName(active.title),
      mimeType: 'text/markdown',
    );
    if (picked == null) return null;
    targetUri = picked.uri;
    displayName = picked.name;
    expectedSource = null;
  }

  final existing = controller.documentForMarkdownPath(targetUri);
  if (existing != null && existing.id != active.id) {
    throw const FormatException('目标文件已在另一个标签页打开。');
  }

  final doc = read().documents[active.id]!;
  if (expectedSource == null || doc.hasMarkdownChanges) {
    if (expectedSource != null) {
      await _verifyAndroidSource(androidChannel, targetUri, expectedSource);
    }
    final encoded = MarkdownCodec().encode(doc);
    await androidChannel.writeDocumentBytes(
      targetUri,
      Uint8List.fromList(utf8.encode(encoded)),
    );
    controller.markMarkdownSaved(
      doc,
      targetUri,
      encoded,
      displayName: displayName,
    );
  } else {
    await _verifyAndroidSource(androidChannel, targetUri, expectedSource);
  }
  return displayName;
}

Future<void> shareMarkdown(
  WorkspaceState Function() read, {
  AndroidDocumentChannel androidChannel = const AndroidDocumentChannel(),
}) async {
  final doc = read().activeDocument;
  final encoded = MarkdownCodec().encode(doc);
  await androidChannel.shareFile(
    fileName: markdownFileName(doc.title),
    mimeType: 'text/markdown',
    bytes: Uint8List.fromList(utf8.encode(encoded)),
  );
}

String _decodePickedMarkdownBytes(Uint8List bytes) {
  if (bytes.contains(0)) {
    throw const FormatException('所选文件包含二进制内容，请选择 UTF-8 编码的 Markdown 文件。');
  }
  try {
    return decodeMarkdownFile(bytes);
  } on FormatException {
    throw const FormatException('仅支持 UTF-8 编码的 Markdown 或纯文本文件。');
  }
}

Future<void> _verifyAndroidSource(
  AndroidDocumentChannel androidChannel,
  String uri,
  String expected,
) async {
  final bytes = await androidChannel.readDocumentBytes(uri);
  if (_decodePickedMarkdownBytes(bytes) != expected) {
    throw const FormatException('原文件已在外部被修改，请另存为 Markdown。');
  }
}

Future<String> _readFile(File file) async =>
    decodeMarkdownFile(await file.readAsBytes());

Future<void> _verifySource(File file, String expected) async {
  if (!await file.exists() || await _readFile(file) != expected) {
    throw const FormatException('磁盘文件已被修改或移走，请另存为 Markdown。');
  }
}

Future<void> _writeFile(
  File file,
  String source, {
  String? expectedSource,
}) async {
  if (Platform.isMacOS) {
    if (expectedSource != null) await _verifySource(file, expectedSource);
    await file.writeAsString(source, flush: true);
    return;
  }
  final staging = await file.parent.createTemp('.mononote-');
  final temporary = File(path.join(staging.path, 'note.md'));
  try {
    await temporary.writeAsString(source, flush: true);
    if (expectedSource != null) await _verifySource(file, expectedSource);
    await temporary.rename(file.path);
  } finally {
    if (await temporary.exists()) await temporary.delete();
    await staging.delete();
  }
}
