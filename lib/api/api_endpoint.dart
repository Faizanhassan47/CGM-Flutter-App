/// One backend route the Flutter app can call.
class ApiEndpoint {
  const ApiEndpoint({
    required this.method,
    required this.path,
    required this.purpose,
    this.worksOnNewNode = true,
  });

  /// HTTP method: GET, POST, PUT, PATCH, DELETE, WS.
  final String method;

  /// Relative path (no leading slash), e.g. `api/Auth/login`.
  final String path;

  /// Short why this call exists.
  final String purpose;

  /// False = client path may 404 on Express `New_node`.
  final bool worksOnNewNode;

  @override
  String toString() => '$method $path — $purpose';
}
