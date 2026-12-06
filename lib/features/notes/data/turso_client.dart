import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'turso_config.dart';

/// Typed parameter passed to a Turso Hrana v2 SQL statement.
class TursoArg {
  const TursoArg._(this.json);

  final Map<String, Object?> json;

  factory TursoArg.text(String value) =>
      TursoArg._({'type': 'text', 'value': value});

  factory TursoArg.integer(int value) =>
      TursoArg._({'type': 'integer', 'value': value.toString()});

  factory TursoArg.real(double value) =>
      TursoArg._({'type': 'float', 'value': value});

  factory TursoArg.nullableText(String? value) =>
      value == null ? const TursoArg._({'type': 'null'}) : TursoArg.text(value);

  factory TursoArg.nullableInt(int? value) => value == null
      ? const TursoArg._({'type': 'null'})
      : TursoArg.integer(value);

  factory TursoArg.boolFlag(bool value) => TursoArg.integer(value ? 1 : 0);
}

/// Single SQL statement inside a Turso `/v2/pipeline` batch.
class TursoStatement {
  const TursoStatement(this.sql, [this.args = const []]);

  final String sql;
  final List<TursoArg> args;

  Map<String, Object?> toRequestJson() => {
    'type': 'execute',
    'stmt': {
      'sql': sql,
      if (args.isNotEmpty) 'args': [for (final arg in args) arg.json],
    },
  };
}

/// Decoded result rows for one executed statement.
class TursoQueryResult {
  const TursoQueryResult({
    required this.columns,
    required this.rows,
    required this.affectedRowCount,
  });

  final List<String> columns;
  final List<Map<String, Object?>> rows;
  final int affectedRowCount;
}

class TursoException implements Exception {
  const TursoException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Cross-platform HTTP Hrana v2 client targeting Turso / libSQL endpoints.
class TursoClient {
  TursoClient({http.Client? httpClient}) : _injectedClient = httpClient;

  final http.Client? _injectedClient;
  http.Client? _ownedClient;

  http.Client get _client => _injectedClient ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  /// Executes [statements] atomically in order over `/v2/pipeline`.
  Future<List<TursoQueryResult>> executePipeline(
    TursoConfig config,
    List<TursoStatement> statements,
  ) async {
    final uri = config.pipelineUri;
    final token = config.token.trim();
    if (uri == null) {
      throw const TursoException('Turso 数据库地址无效，请检查 libsql:// 或 https:// 地址。');
    }
    if (token.isEmpty) {
      throw const TursoException('尚未配置 Turso Auth Token。');
    }

    final payload = jsonEncode({
      'requests': [
        for (final stmt in statements) stmt.toRequestJson(),
        const {'type': 'close'},
      ],
    });

    final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: payload,
          )
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const TursoException('连接 Turso 数据库超时，请检查当前网络环境。');
    } catch (error) {
      throw TursoException('无法连接 Turso 数据库：$error');
    }

    final responseBody = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw TursoException(
        'Turso 认证失败（HTTP ${response.statusCode}），请检查 Auth Token 是否正确或已过期。',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TursoException(
        'Turso 请求失败（HTTP ${response.statusCode}）：${_summarizeBody(responseBody)}',
        statusCode: response.statusCode,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(responseBody);
    } catch (_) {
      throw const TursoException('Turso 返回了无法解析的响应内容。');
    }
    if (decoded is! Map<String, Object?>) {
      throw const TursoException('Turso 响应格式异常。');
    }

    final rawResults = decoded['results'];
    if (rawResults is! List<Object?>) {
      throw const TursoException('Turso 响应缺少 results 字段。');
    }

    final parsed = <TursoQueryResult>[];
    final limit = rawResults.length < statements.length
        ? rawResults.length
        : statements.length;
    for (var i = 0; i < limit; i++) {
      final entry = rawResults[i];
      if (entry is! Map<String, Object?>) continue;
      if (entry['type'] == 'error') {
        final err = entry['error'];
        final msg = err is Map<String, Object?>
            ? (err['message'] as String? ?? 'SQL 执行错误')
            : 'SQL 执行错误';
        throw TursoException('Turso SQL 错误：$msg');
      }
      final resp = entry['response'];
      if (resp is! Map<String, Object?>) continue;
      final res = resp['result'];
      if (res is! Map<String, Object?>) {
        parsed.add(
          const TursoQueryResult(columns: [], rows: [], affectedRowCount: 0),
        );
        continue;
      }
      parsed.add(_decodeQueryResult(res));
    }
    return parsed;
  }

  TursoQueryResult _decodeQueryResult(Map<String, Object?> res) {
    final rawCols = res['cols'] as List<Object?>? ?? const [];
    final cols = <String>[
      for (final col in rawCols.whereType<Map<String, Object?>>())
        col['name'] as String? ?? '',
    ];
    final rawRows = res['rows'] as List<Object?>? ?? const [];
    final rows = <Map<String, Object?>>[];
    for (final rawRow in rawRows.whereType<List<Object?>>()) {
      final map = <String, Object?>{};
      for (var c = 0; c < cols.length && c < rawRow.length; c++) {
        map[cols[c]] = _decodeCell(rawRow[c]);
      }
      rows.add(map);
    }
    return TursoQueryResult(
      columns: cols,
      rows: rows,
      affectedRowCount: res['affected_row_count'] as int? ?? 0,
    );
  }

  Object? _decodeCell(Object? cell) {
    if (cell is! Map<String, Object?>) return null;
    final type = cell['type'] as String?;
    final value = cell['value'];
    return switch (type) {
      'null' || null => null,
      'integer' => value is int ? value : int.tryParse(value.toString()),
      'float' => value is num
          ? value.toDouble()
          : double.tryParse(value.toString()),
      'text' => value?.toString(),
      'blob' => cell['base64'],
      _ => value,
    };
  }

  String _summarizeBody(String body) {
    final trimmed = body.trim();
    if (trimmed.length <= 160) return trimmed;
    return '${trimmed.substring(0, 160)}…';
  }
}
