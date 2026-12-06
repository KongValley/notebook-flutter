import 'turso_config.dart';
import 'turso_config_native.dart'
    if (dart.library.js_interop) 'turso_config_web.dart'
    as platform;

TursoConfigStore? createPlatformTursoConfigStore() =>
    platform.createTursoConfigStore();
