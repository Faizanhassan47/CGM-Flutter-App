import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Family circle.
abstract final class FamilyApis {
  FamilyApis._();

  static const me = Endpoints.me;
  static const profileGet = Endpoints.me;
  static const familyGet = Endpoints.familyGet;
  static const familyMembers = Endpoints.familyMembers;
  static const familyCreate = Endpoints.familyCreate;
  static const familyJoin = Endpoints.familyJoin;
  static const familyLeave = Endpoints.familyLeave;
  static const familyDelete = Endpoints.familyDelete;
  static const familyThresholds = Endpoints.familyThresholds;

  static const List<ApiEndpoint> all = [
    profileGet,
    familyGet,
    familyMembers,
    familyCreate,
    familyJoin,
    familyLeave,
    familyDelete,
    familyThresholds,
  ];
}
