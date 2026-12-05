part of '../../services/api_service.dart';

/// Family & Caregiver Circle API methods for [ApiService].
mixin FamilyApiMixin on ApiServiceBase {
  // ===========================================================================
  // 8. FAMILY & CAREGIVER CIRCLE APIS
  // ===========================================================================

  /// Fetch current family circle details.
  Future<Map<String, dynamic>?> getFamily() async {
    try {
      final res = await get(ApiRoutes.family);
      return res is Map<String, dynamic> ? res : null;
    } catch (_) {
      return null;
    }
  }

  /// Fetch members in current family circle.
  Future<List<dynamic>> getFamilyMembers() async {
    try {
      final res = await get(ApiRoutes.familyMembers);
      return res is List ? res : [];
    } catch (_) {
      return [];
    }
  }

  /// Create a new family circle.
  Future<Map<String, dynamic>> createFamily() async {
    final res = await post(ApiRoutes.familyCreate, const {});
    return ApiService._map(res);
  }

  /// Join existing family circle with referral code.
  Future<void> joinFamily(String inviteCode) async {
    await post(ApiRoutes.familyJoin, {'referralCode': inviteCode});
  }

  /// Leave family circle.
  Future<void> leaveFamily() async {
    await post(ApiRoutes.familyLeave, const {});
  }

  /// Delete/dissolve entire family circle (for owner/admin).
  Future<void> deleteFamily() async {
    await delete(ApiRoutes.family);
  }

  /// Remove member from family circle.
  Future<void> removeFamilyMember(int memberId) async {
    await delete(ApiRoutes.familyMember(memberId));
  }

  /// Update family member role.
  Future<void> updateFamilyMemberRole(int memberId, String role) async {
    await put(ApiRoutes.familyMemberRole(memberId), {'role': role});
  }

  /// Update family circle alert thresholds (Low and High glucose).
  Future<void> updateFamilyThresholds({
    double? lowThreshold,
    double? highThreshold,
  }) async {
    await put(ApiRoutes.familyThresholds, {
      if (lowThreshold != null) 'lowThreshold': lowThreshold,
      if (highThreshold != null) 'highThreshold': highThreshold,
    });
  }

  /// Update alert preference for a specific family member (admin can add/remove notifications).
  Future<void> setFamilyMemberAlerts(
    int memberUserId, {
    required bool receiveAlerts,
  }) async {
    await put(ApiRoutes.familyMemberAlerts(memberUserId), {
      'receiveAlerts': receiveAlerts,
    });
  }

  /// Get specific family member's weekly report summary.
  Future<Map<String, dynamic>> getFamilyMemberReport(int memberUserId) async {
    final res = await get(ApiRoutes.familyMemberReportSummary(memberUserId));
    return ApiService._map(res);
  }
}
