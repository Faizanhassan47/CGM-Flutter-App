import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Reports (`lib/features/reports/presentation/reports_screen.dart`).
abstract final class ReportsApis {
  ReportsApis._();

  static const glucoseSummary = Endpoints.glucoseSummary;
  static const glucoseHistory = Endpoints.glucoseHistory;
  static const reportsDetailed = Endpoints.reportsDetailed;

  static const List<ApiEndpoint> all = [
    glucoseSummary,
    glucoseHistory,
    reportsDetailed,
  ];
}
