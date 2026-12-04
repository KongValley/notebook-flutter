import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Picked document payload returned from Android Storage Access Framework.
@immutable
class AndroidPickedDocument {
  const AndroidPickedDocument({
    required this.uri,
    required this.name,
    required this.bytes,
  });

  final String uri;
  final String name;
  final Uint8List bytes;
}

/// Destination URI and display name returned when creating a document via SAF.
@immutable
class AndroidSaveTarget {
  const AndroidSaveTarget({required this.uri, required this.name});

  final String uri;
  final String name;
}

/// Bridge to Android SAF document pickers, content writes, sharing, and app storage.
class AndroidDocumentChannel {
  const AndroidDocumentChannel({
    this._channel = const MethodChannel('com.mononote/android_files'),
  });

  final MethodChannel _channel;

  Future<String?> getAppStoragePath() async {
    try {
      return await _channel.invokeMethod<String>('getAppStoragePath');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<AndroidPickedDocument?> openMarkdownDocument() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'openMarkdownDocument',
      );
      if (result == null) return null;
      final uri = result['uri'] as String?;
      final name = result['name'] as String?;
      final rawBytes = result['bytes'];
      if (uri == null || name == null || rawBytes is! Uint8List) {
        throw const FormatException('无法读取所选文件的数据。');
      }
      return AndroidPickedDocument(uri: uri, name: name, bytes: rawBytes);
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '无法打开所选文档。');
    }
  }

  Future<AndroidSaveTarget?> pickSaveDocument({
    required String suggestedName,
    required String mimeType,
  }) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'pickSaveDocument',
        {'suggestedName': suggestedName, 'mimeType': mimeType},
      );
      if (result == null) return null;
      final uri = result['uri'] as String?;
      final name = result['name'] as String?;
      if (uri == null || name == null) {
        throw const FormatException('无法获取保存位置。');
      }
      return AndroidSaveTarget(uri: uri, name: name);
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '无法打开系统保存对话框。');
    }
  }

  Future<Uint8List> readDocumentBytes(String uri) async {
    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
        'readDocumentBytes',
        {'uri': uri},
      );
      if (bytes == null) {
        throw const FormatException('原文件无法访问，请另存为 Markdown。');
      }
      return bytes;
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '无法读取原文件，请另存为 Markdown。');
    }
  }

  Future<void> writeDocumentBytes(String uri, Uint8List bytes) async {
    try {
      await _channel.invokeMethod<bool>('writeDocumentBytes', {
        'uri': uri,
        'bytes': bytes,
      });
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '当前文件不可写，请使用「另存为 Markdown」。');
    }
  }

  Future<void> shareFile({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    try {
      await _channel.invokeMethod<bool>('shareFile', {
        'fileName': fileName,
        'mimeType': mimeType,
        'bytes': bytes,
      });
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '无法调用系统分享。');
    }
  }
}
