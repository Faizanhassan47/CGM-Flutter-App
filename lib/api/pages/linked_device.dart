import '../api_endpoint.dart';
import '../endpoints.dart';

/// Linked device screen has no direct HTTP; uses state loaded earlier.
abstract final class LinkedDeviceApis {
  LinkedDeviceApis._();

  static const sensorsActive = Endpoints.sensorsActive;

  static const List<ApiEndpoint> all = [sensorsActive];
}
