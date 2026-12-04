import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by History (`lib/screens/history/history_screen.dart`).
///
/// Pagination: `GET api/Glucose/history?page=&pageSize=100` until `hasMore=false`.
abstract final class HistoryApis {
  HistoryApis._();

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
