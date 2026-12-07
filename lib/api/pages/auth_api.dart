part of '../../services/api_service.dart';

/// Authentication & Account Management API methods for [ApiService].
mixin AuthApiMixin on ApiServiceBase {
  // ===========================================================================
  // 1. AUTHENTICATION & ACCOUNT APIS
  // ===========================================================================

  /// Standard email & password login.
  Future<Map<String, dynamic>> login(String email, String password) async {
    late final http.Response response;
    try {
      response = await _client
          .post(
            _uri(ApiRoutes.authLogin),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email,
              'password': password,
              'rememberMe': true,
              'deviceInfo': 'Circle Flutter CGM',
            }),
          )
          .timeout(const Duration(seconds: 20));
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(ApiException.networkMessageFor(e), data: {'cause': '$e'});
    }
    final data = _decode(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        ApiService._message(data, 'Login failed.'),
        statusCode: response.statusCode,
        data: data is Map ? ApiService._map(data) : null,
      );
    }
    await _saveTokens('${data['accessToken']}', '${data['refreshToken']}');
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Social OAuth login (Google, Apple, etc.).
  Future<Map<String, dynamic>> socialLogin({
    required String provider,
    required String idToken,
    String? fullName,
    String? photoUrl,
  }) async {
    final data = await _publicPost(ApiRoutes.authSocial, {
      'provider': provider,
      'idToken': idToken,
      if (fullName != null && fullName.isNotEmpty) 'fullName': fullName,
      if (photoUrl != null && photoUrl.trim().isNotEmpty) 'photoUrl': photoUrl.trim(),
      'deviceInfo': 'Circle Flutter CGM',
    });
    await _saveTokens('${data['accessToken']}', '${data['refreshToken']}');
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Start email/password signup (sends OTP). The Users row is created only
  /// after [verifyEmail] succeeds — no auth tokens until then.
  Future<Map<String, dynamic>> register(
    String fullName,
    String email,
    String password, {
    String? phoneNumber,
    String? dateOfBirth,
    String? gender,
    String preferredGlucoseUnit = 'mg/dL',
  }) async {
    final data = await _publicPost(ApiRoutes.authRegister, {
      'fullName': fullName,
      'email': email,
      'password': password,
      if (phoneNumber?.trim().isNotEmpty == true)
        'phoneNumber': phoneNumber!.trim(),
      if (dateOfBirth?.trim().isNotEmpty == true)
        'dateOfBirth': dateOfBirth!.trim(),
      if (gender?.trim().isNotEmpty == true) 'gender': gender!.trim(),
      'preferredGlucoseUnit': preferredGlucoseUnit,
      // Lets backend assign Users.Role = User for mobile signups.
      'deviceInfo': 'Circle Flutter CGM',
    });
    final map = ApiService._map(data);
    final access = map['accessToken']?.toString();
    final refresh = map['refreshToken']?.toString();
    if (access != null &&
        access.isNotEmpty &&
        refresh != null &&
        refresh.isNotEmpty) {
      await _saveTokens(access, refresh);
    }
    return map;
  }

  /// Confirm signup email with the 6-digit code (issues auth tokens).
  Future<Map<String, dynamic>> verifyEmail({
    required String email,
    required String code,
  }) async {
    final data = await _publicPost(ApiRoutes.authVerifyEmail, {
      'email': email,
      'code': code,
      // Lets backend assign Users.Role = User for mobile signups.
      'deviceInfo': 'Circle Flutter CGM',
    });
    final map = ApiService._map(data);
    await _saveTokens('${map['accessToken']}', '${map['refreshToken']}');
    return map;
  }

  /// Resend signup email verification code.
  Future<void> resendEmailVerification(String email) => _publicPost(
        ApiRoutes.authResendVerification,
        {'email': email},
      ).then((_) {});

  /// Send password reset verification code to email.
  Future<Map<String, dynamic>> forgotPassword(String email) async {
    final res = await _publicPost(ApiRoutes.authForgotPassword, {
      'email': email,
    });
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Verify 6-digit password reset code.
  Future<Map<String, dynamic>> verifyResetCode({
    required String email,
    required String code,
  }) async {
    final res = await _publicPost(ApiRoutes.authVerifyResetCode, {
      'email': email,
      'code': code,
    });
    return ApiService._map(res);
  }

  /// Reset password using verification token or code.
  Future<void> resetPassword({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    await _publicPost(ApiRoutes.authResetPassword, {
      'email': email,
      // Backend accepts OTP code or verified reset token under any of these keys.
      'code': token,
      'token': token,
      'tokenOrCode': token,
      'newPassword': newPassword,
    });
  }

  /// Change password for currently authenticated user.
  Future<Map<String, dynamic>> changePassword({
    String? currentPassword,
    required String newPassword,
  }) async {
    final res = await post(ApiRoutes.authChangePassword, {
      if (currentPassword != null && currentPassword.isNotEmpty)
        'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
    final map = res is Map<String, dynamic> ? res : <String, dynamic>{};
    final access = map['accessToken']?.toString();
    final refresh = map['refreshToken']?.toString();
    if (access != null &&
        access.isNotEmpty &&
        refresh != null &&
        refresh.isNotEmpty) {
      await _saveTokens(access, refresh);
    }
    return map;
  }

  /// Logout current session and revoke tokens.
  Future<void> logout() async {
    try {
      await post(ApiRoutes.authLogout, const {});
    } catch (_) {}
    await _clearTokens();
  }

  /// Permanently delete the user's account.
  Future<void> deleteAccount() async {
    await delete(ApiRoutes.authAccount);
    await _clearTokens();
  }
}
