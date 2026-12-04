import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../models/note_models.dart';
import '../state/workspace_controller.dart';
import 'android_document_channel.dart';
import 'markdown_file_format.dart';
import 'markdown_file_native.dart'
    if (dart.library.js_interop) 'markdown_file_web.dart'
    as platform;
import 'note_export_renderer.dart' deferred as export_renderer;

enum NoteExportFormat {
  png('PNG 图片', 'image/png', 'public.png'),
  pdf('PDF', 'application/pdf', 'com.adobe.pdf');

  const NoteExportFormat(this.label, this.mimeType, this.typeIdentifier);

  final String label;
  final String mimeType;
  final String typeIdentifier;

  XTypeGroup get fileType => XTypeGroup(
    label: label,
    extensions: [name],
    uniformTypeIdentifiers: [typeIdentifier],
  );

  Future<Uint8List> render(NoteDocument document) async {
    await export_renderer.loadLibrary();
    return switch (this) {
      png => export_renderer.renderNotePng(document),
      pdf => export_renderer.renderNotePdf(document),
    };
  }
}

final noteExportsProvider = Provider<NoteExports>((ref) {
  return NoteExports(() => ref.read(workspaceProvider).activeDocument);
});

class NoteExports {
  NoteExports(
    this._readDocument, {
    this._androidChannel = const AndroidDocumentChannel(),
  });

  final NoteDocument Function() _readDocument;
  final AndroidDocumentChannel _androidChannel;
  bool _busy = false;

  Future<void> export(BuildContext context, NoteExportFormat format) async {
    if (_busy) return;
    _busy = true;
    final document = _readDocument();
    final name = noteFileName(document.title, format.name);
    final messages = ScaffoldMessenger.of(context);

    void showStatus(String text, {bool working = false}) {
      if (!messages.mounted) return;
      messages
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            duration: working
                ? const Duration(minutes: 5)
                : const Duration(seconds: 4),
          ),
        );
    }

    try {
      if (platform.usesCustomAndroidPicker) {
        final target = await _androidChannel.pickSaveDocument(
          suggestedName: name,
          mimeType: format.mimeType,
        );
        if (target == null) return;
        showStatus('正在导出 ${format.label}…', working: true);
        final bytes = await format.render(document);
        await _androidChannel.writeDocumentBytes(target.uri, bytes);
        showStatus('已导出 · ${target.name}');
        return;
      }

      var destination = name;
      if (!kIsWeb) {
        final location = await getSaveLocation(
          acceptedTypeGroups: [format.fileType],
          suggestedName: name,
        );
        if (location == null) return;
        destination = location.path;
        if (path.extension(destination).toLowerCase() != '.${format.name}') {
          throw FormatException('请使用 .${format.name} 文件扩展名。');
        }
      }
      showStatus('正在导出 ${format.label}…', working: true);
      final bytes = await format.render(document);
      await XFile.fromData(
        bytes,
        name: name,
        mimeType: format.mimeType,
      ).saveTo(destination);
      showStatus('${kIsWeb ? '已发起下载' : '已导出'} · ${path.basename(destination)}');
    } catch (error) {
      final detail = error is FormatException
          ? error.message
          : error.toString();
      showStatus('${format.label} 导出失败 · $detail');
    } finally {
      _busy = false;
    }
  }

  Future<void> share(BuildContext context, NoteExportFormat format) async {
    if (_busy) return;
    _busy = true;
    final document = _readDocument();
    final name = noteFileName(document.title, format.name);
    final messages = ScaffoldMessenger.of(context);

    void showStatus(String text, {bool working = false}) {
      if (!messages.mounted) return;
      messages
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            duration: working
                ? const Duration(minutes: 5)
                : const Duration(seconds: 4),
          ),
        );
    }

    try {
      showStatus('正在准备分享 ${format.label}…', working: true);
      final bytes = await format.render(document);
      if (messages.mounted) messages.removeCurrentSnackBar();
      await _androidChannel.shareFile(
        fileName: name,
        mimeType: format.mimeType,
        bytes: bytes,
      );
    } catch (error) {
      final detail = error is FormatException
          ? error.message
          : error.toString();
      showStatus('${format.label} 分享失败 · $detail');
    } finally {
      _busy = false;
    }
  }
}
