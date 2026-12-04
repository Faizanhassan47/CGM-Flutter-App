import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Privacy & security.
abstract final class PrivacySecurityApis {
  PrivacySecurityApis._();

  static const profileGet = Endpoints.profileGet;
  static const changePassword = Endpoints.changePassword;
  static const deleteAccount = Endpoints.deleteAccount;

  static const List<ApiEndpoint> all = [
    profileGet,
    changePassword,
    deleteAccount,
  ];
}
