import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by History (`lib/features/history/presentation/history_screen.dart`).
///
/// Pagination: `GET api/Glucose/history?page=&pageSize=50` until `hasMore=false`,
/// then History screen shows **Load more** / scroll-to-load the next 50.
abstract final class HistoryApis {
  HistoryApis._();

  /// Server page size for History (matches `glucose.service` history max).
  static const int pageSize = 50;

  static const glucoseHistory = Endpoints.glucoseHistory;
  static const glucoseSummary = Endpoints.glucoseSummary;
  static const glucoseSyncBulk = Endpoints.glucoseSyncBulk;
  static const glucoseMeasurement = Endpoints.glucoseMeasurement;

  static const List<ApiEndpoint> all = [
    glucoseHistory,
    glucoseSummary,
    glucoseSyncBulk,
    glucoseMeasurement,
  ];
}
