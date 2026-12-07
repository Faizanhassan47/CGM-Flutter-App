import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Patient profile onboarding.
abstract final class PatientProfileSetupApis {
  PatientProfileSetupApis._();

  static const me = Endpoints.me;
  static const profilePut = Endpoints.profilePut;
  static const deleteAccount = Endpoints.deleteAccount;

  static const List<ApiEndpoint> all = [me, profilePut, deleteAccount];
}
