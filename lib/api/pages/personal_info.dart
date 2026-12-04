import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Personal info.
abstract final class PersonalInfoApis {
  PersonalInfoApis._();

  static const profilePut = Endpoints.profilePut;
  static const profilePicturePost = Endpoints.profilePicturePost;
  static const profilePictureGet = Endpoints.profilePictureGet;

  static const List<ApiEndpoint> all = [
    profilePut,
    profilePicturePost,
    profilePictureGet,
  ];
}
