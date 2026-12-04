import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Profile hub.
abstract final class ProfileApis {
  ProfileApis._();

  static const profileGet = Endpoints.profileGet;
  static const profilePut = Endpoints.profilePut;
  static const profilePictureGet = Endpoints.profilePictureGet;
  static const profilePicturePost = Endpoints.profilePicturePost;
  static const logout = Endpoints.logout;

  static const List<ApiEndpoint> all = [
    profileGet,
    profilePut,
    profilePictureGet,
    profilePicturePost,
    logout,
  ];
}
