import '../../../core/constants/api_routes.dart';
import '../../../services/api_service.dart';
import 'home_dashboard_model.dart';

/// Cache-first Home dashboard loader with in-flight request dedupe.
///
/// Scoped per authenticated user — call [clear] on logout.
class HomeRepository {
  HomeRepository._();
  static final HomeRepository instance = HomeRepository._();

  static const cacheTtl = Duration(minutes: 2);

  ApiService? _api;
  String? _accountKey;
  HomeDashboard? _cache;
  DateTime? _cachedAt;
  Future<HomeDashboard>? _inflight;

  void bind(ApiService api, {String? accountKey}) {
    if (_accountKey != null &&
        accountKey != null &&
        _accountKey != accountKey) {
      clear();
    }
    _api = api;
    _accountKey = accountKey;
  }

  void clear() {
    _cache = null;
    _cachedAt = null;
    _inflight = null;
    _accountKey = null;
  }

  HomeDashboard? get cached => _cache;

  bool get hasFreshCache {
    if (_cache == null || _cachedAt == null) return false;
    return DateTime.now().difference(_cachedAt!) < cacheTtl;
  }

  /// Returns cached data when fresh unless [force] is true.
  /// Optional [api] binds / reuses the shared client for callers that race
  /// [ensureHomeReadingsLoaded].
  Future<HomeDashboard> loadDashboard({
    bool force = false,
    int hours = 24,
    int pageSize = 50,
    Object? api,
  }) async {
    if (api is ApiService) bind(api);
    final client = _api;
    if (client == null) {
      throw StateError('HomeRepository.bind(api) required before load');
    }

    if (!force && hasFreshCache) return _cache!;
    if (_inflight != null) return _inflight!;

    final future = _fetch(client, hours: hours, pageSize: pageSize);
    _inflight = future;
    try {
      final dash = await future;
      _cache = dash;
      _cachedAt = DateTime.now();
      return dash;
    } finally {
      _inflight = null;
    }
  }

  Future<HomeDashboard> _fetch(
    ApiService api, {
    required int hours,
    required int pageSize,
  }) async {
    final res = await api.get(
      ApiRoutes.homeDashboard,
      query: {'hours': hours, 'pageSize': pageSize},
    );
    final map = res is Map<String, dynamic>
        ? res
        : <String, dynamic>{'data': res};
    return HomeDashboard.fromJson(map);
  }
}
