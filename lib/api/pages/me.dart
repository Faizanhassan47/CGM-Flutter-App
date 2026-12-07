import '../api_endpoint.dart';
import '../endpoints.dart';

/// "Me" context — current user profile snapshot.
///
/// Fetched once at login / account create and cached locally ([MeStore]).
/// Re-hit only from Profile, Family Circle, and Patient Profile Setup.
abstract final class MeApis {
  MeApis._();

  /// Same backend route as profile GET; treated as the Me context API.
  static const me = Endpoints.me;

  static const List<ApiEndpoint> all = [me];
}
