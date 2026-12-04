import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Diet assistant.
abstract final class DietAssistantApis {
  DietAssistantApis._();

  static const chat = Endpoints.dietAssistantChat;

  static const List<ApiEndpoint> all = [chat];
}
