/// Circle CGM API catalog — importable while coding screens/services.
///
/// ```dart
/// import 'package:aima_cgm/api/api.dart';
///
/// // All endpoints
/// for (final e in Endpoints.allStatic) print(e);
///
/// // Home screen only
/// for (final e in HomeApis.all) print('${e.method} ${e.path}');
/// ```
library;

export 'api_endpoint.dart';
export 'axios_instance.dart';
export 'endpoints.dart';
export 'pages/pages.dart';
