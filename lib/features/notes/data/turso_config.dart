/// Connection configuration for syncing MonoNote workspaces with Turso / libSQL.
class TursoConfig {
  const TursoConfig({
    this.url = defaultUrl,
    this.token = defaultToken,
    this.autoSync = true,
  });

  static const String defaultUrl = String.fromEnvironment(
    'TURSO_URL',
    defaultValue: 'libsql://notebook-kongvalley.aws-ap-northeast-1.turso.io',
  );

  static const String defaultToken = String.fromEnvironment('TURSO_TOKEN');

  final String url;
  final String token;
  final bool autoSync;

  bool get isConfigured =>
      normalizeHttpBase(url) != null && token.trim().isNotEmpty;

  TursoConfig copyWith({String? url, String? token, bool? autoSync}) {
    return TursoConfig(
      url: url ?? this.url,
      token: token ?? this.token,
      autoSync: autoSync ?? this.autoSync,
    );
  }

  Map<String, Object?> toJson() => {
    'url': url.trim(),
    'token': token.trim(),
    'autoSync': autoSync,
  };

  factory TursoConfig.fromJson(Map<String, Object?> json) {
    final rawUrl = (json['url'] as String?)?.trim() ?? '';
    final rawToken = (json['token'] as String?)?.trim() ?? '';
    return TursoConfig(
      url: rawUrl.isEmpty ? defaultUrl : rawUrl,
      token: rawToken.isEmpty ? defaultToken : rawToken,
      autoSync: json['autoSync'] as bool? ?? true,
    );
  }

  /// Normalizes `libsql://` / `https://` / `http://` endpoints to base HTTPS URI.
  static Uri? normalizeHttpBase(String rawUrl) {
    var trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('libsql://')) {
      trimmed = 'https://${trimmed.substring('libsql://'.length)}';
    } else if (trimmed.startsWith('wss://')) {
      trimmed = 'https://${trimmed.substring('wss://'.length)}';
    } else if (trimmed.startsWith('ws://')) {
      trimmed = 'http://${trimmed.substring('ws://'.length)}';
    } else if (!trimmed.contains('://')) {
      trimmed = 'https://$trimmed';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.host.isEmpty) return null;
    if (parsed.scheme != 'https' && parsed.scheme != 'http') return null;
    return parsed;
  }

  /// Resolves the Turso Hrana v2 HTTP pipeline endpoint URI.
  Uri? get pipelineUri {
    final base = normalizeHttpBase(url);
    if (base == null) return null;
    var pathStr = base.path;
    if (pathStr.endsWith('/v2/pipeline')) return base;
    if (pathStr.endsWith('/')) {
      pathStr = pathStr.substring(0, pathStr.length - 1);
    }
    return base.replace(path: '$pathStr/v2/pipeline');
  }
}

/// Platform persistence interface for local Turso connection credentials.
abstract class TursoConfigStore {
  Future<TursoConfig> load();
  Future<void> save(TursoConfig config);
  Future<void> clear();
}
