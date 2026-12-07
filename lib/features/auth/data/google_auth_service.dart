import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../../../core/constants/app_config.dart';

/// Google Sign-In for google_sign_in 6.x (`signIn` + `authentication`).
class GoogleAuthService {
  GoogleAuthService._();

  static GoogleSignIn? _client;

  static GoogleSignIn _clientOrThrow() {
    final serverClientId = AppConfig.googleServerClientId;
    if (serverClientId.isEmpty) {
      throw StateError(
        'GOOGLE_SERVER_CLIENT_ID is not configured. Call AppConfig.load() first.',
      );
    }
    return _client ??= GoogleSignIn(
      serverClientId: serverClientId,
      scopes: const ['email', 'profile'],
    );
  }

  /// Clears the cached Google session so the next sign-in shows the account picker.
  static Future<void> signOut() async {
    final client = _client;
    if (client == null) return;
    try {
      await client.signOut();
    } catch (_) {}
    try {
      await client.disconnect();
    } catch (_) {}
  }

  /// Returns null when the user cancels.
  /// Always clears the previous Google session first so multi-account users
  /// can pick a different Gmail after logout.
  static Future<GoogleSignInAccount?> signIn() async {
    final client = _clientOrThrow();
    try {
      await client.signOut();
    } catch (_) {}
    try {
      return await client.signIn();
    } on PlatformException catch (e, stack) {
      debugPrint(
        '[GoogleAuth] PlatformException code=${e.code} message=${e.message} '
        'details=${e.details}',
      );
      debugPrintStack(stackTrace: stack);
      // Surface SHA-1 / Firebase misconfig instead of a silent null return.
      final detail = '${e.code} ${e.message} ${e.details}'.toLowerCase();
      if (detail.contains('10') || detail.contains('developer_error')) {
        throw StateError(
          'ApiException: 10 DEVELOPER_ERROR — add this app SHA-1 in Firebase '
          '(Android app com.aima.circle), then retry Google sign-in.',
        );
      }
      rethrow;
    }
  }

  /// Current Google account photo without prompting (null if signed out).
  static Future<String?> currentPhotoUrl() async {
    try {
      final client = _clientOrThrow();
      var account = client.currentUser;
      account ??= await client.signInSilently();
      final url = account?.photoUrl?.trim();
      if (url == null || url.isEmpty) return null;
      return url;
    } catch (_) {
      return null;
    }
  }
}
