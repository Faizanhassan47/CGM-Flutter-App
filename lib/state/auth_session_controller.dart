part of 'app_controller.dart';

mixin AuthSessionControllerMixin on AppControllerBase {
  Future<void> _persistProfileCompleted(bool value) async {
    profileCompleted = value;
    _cachedProfileCompleted = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(AppControllerBase._profileCompletedKey, value);
    } catch (_) {}
  }
  bool _isExternalGooglePhoto(String url) {
    final lower = url.toLowerCase();
    return lower.contains('googleusercontent.com') ||
        lower.contains('ggpht.com') ||
        lower.startsWith('https://lh3.') ||
        lower.startsWith('http://lh3.');
  }
  bool _looksLikeUploadedAvatar(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty || _isExternalGooglePhoto(v)) return false;
    if (v.startsWith('avatars/')) return true;
    if (v.contains('/avatars/')) return true;
    if (v.contains('/api/Profile/picture')) return true;
    if (v.startsWith('http://') || v.startsWith('https://')) return true;
    return false;
  }
  void ensureProfilePictureResolved() {
    final raw = profilePictureUrl?.trim();
    if (raw == null || raw.isEmpty) return;
    if (raw.startsWith('http://') || raw.startsWith('https://')) return;
    final resolved = resolveProfilePictureUrl(raw);
    if (resolved != null && resolved != raw) {
      profilePictureUrl = resolved;
      notifyListeners();
    }
  }
  Future<bool> hydrateMeFromLocal() async {
    final data = await MeStore.load();
    if (data == null || data.isEmpty) return true;
    if (!MeStore.isActive(data)) return false;
    await _applyMeData(data, persist: false);
    return true;
  }
  Future<void> refreshMe() async {
    try {
      final data = await api.getProfile();
      if (data.isEmpty) return;
      if (data['isActive'] == false) {
        await _forceLogoutInactive();
        return;
      }
      await MeStore.save(data);
      await _applyMeData(data, persist: true);
    } on ApiException catch (e) {
      // Backend returns 404 when the user is missing or IsActive=0.
      if (e.statusCode == 404) {
        await _forceLogoutInactive();
        return;
      }
      if (e.statusCode == 401) {
        // Soft refresh handled by Axios; keep local me on transient auth noise.
        return;
      }
      rethrow;
    } catch (_) {}
  }
  Future<void> loadUserProfile() => refreshMe();
  Future<void> _forceLogoutInactive() async {
    debugPrint('[Me] user inactive — clearing session');
    await MeStore.clear();
    authenticated = false;
    await _persistProfileCompleted(false);
    try {
      await api.logout();
    } catch (_) {}
    _bumpSession();
    notifyListeners();
  }
  Future<void> _applyMeData(
    Map<String, dynamic> data, {
    required bool persist,
  }) async {
    fullName = data['fullName']?.toString().trim().isNotEmpty == true
        ? data['fullName'].toString()
        : fullName;
    userEmail = data['email']?.toString() ?? userEmail;
    phoneNumber = data['phoneNumber']?.toString() ?? phoneNumber;
    final dobRaw = data['dateOfBirth'];
    if (dobRaw != null && '$dobRaw'.trim().isNotEmpty) {
      dateOfBirth = DeviceTime.dateOfBirthOnly(dobRaw);
    }
    gender = data['gender']?.toString() ?? gender;
    final pic = data['profilePictureUrl']?.toString().trim();
    final hasCustom = data['hasCustomProfilePicture'] == true ||
        _looksLikeUploadedAvatar(pic);
    hasCustomProfilePicture = hasCustom;
    authProvider = data['authProvider']?.toString() ?? authProvider;
    final resolved =
        (pic != null && pic.isNotEmpty) ? resolveProfilePictureUrl(pic) : null;
    if (resolved != null) {
      profilePictureUrl = resolved;
    } else if (!hasCustom) {
      await _restoreGooglePhotoIfNeeded();
    } else {
      profilePictureUrl = null;
    }
    hasPassword = data['hasPassword'] == true;
    preferredGlucoseUnit =
        data['preferredGlucoseUnit']?.toString() ?? preferredGlucoseUnit;
    language = data['language']?.toString() ?? language;
    final nextReferral = data['referralCode']?.toString().trim();
    if (nextReferral != null && nextReferral.isNotEmpty) {
      referralCode = nextReferral;
    }
    emailVerified = data['emailVerified'] == true || emailVerified;
    final wasComplete = profileCompleted;
    final nextComplete = data['profileCompleted'] == true;
    if (wasComplete != nextComplete) {
      await _persistProfileCompleted(nextComplete);
      _bumpSession();
    } else if (nextComplete && persist) {
      await _persistProfileCompleted(true);
    }
    bedTime = data['bedTime']?.toString() ?? bedTime;
    wakeTime = data['wakeTime']?.toString() ?? wakeTime;
    if (data['targetLow'] != null) {
      targetLow = (data['targetLow'] as num).toDouble();
    }
    if (data['targetHigh'] != null) {
      targetHigh = (data['targetHigh'] as num).toDouble();
    }
    if (data['urgentLowThreshold'] != null) {
      urgentLowThreshold = (data['urgentLowThreshold'] as num).toDouble();
    }
    if (data['urgentHighThreshold'] != null) {
      urgentHighThreshold = (data['urgentHighThreshold'] as num).toDouble();
    }
    if (data['nightLowThreshold'] != null) {
      nightLowThreshold = (data['nightLowThreshold'] as num).toDouble();
    }
    if (data['nightHighThreshold'] != null) {
      nightHighThreshold = (data['nightHighThreshold'] as num).toDouble();
    }
    if (data['nightAlertsEnabled'] != null) {
      nightAlertsEnabled = data['nightAlertsEnabled'] == true;
    }
    if (data['pushNotificationsEnabled'] != null) {
      pushNotifications = data['pushNotificationsEnabled'] == true;
    }
    if (data['criticalGlucoseAlertsEnabled'] != null) {
      criticalAlerts = data['criticalGlucoseAlertsEnabled'] == true;
    }
    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('pref_push', pushNotifications);
      await prefs.setBool('pref_critical', criticalAlerts);
      unawaited(persistLocalGlucoseThresholds());
    }
    notifyListeners();
  }

  /// Login `glucoseThresholds` → memory + Circle Media/Data file.
  @override
  Future<void> applyAuthGlucoseThresholds(Map<String, dynamic> authRes) async {
    final raw = authRes['glucoseThresholds'] is Map
        ? Map<String, dynamic>.from(authRes['glucoseThresholds'] as Map)
        : (authRes['user'] is Map
            ? Map<String, dynamic>.from(authRes['user'] as Map)
            : null);
    if (raw == null) return;
    if (raw['targetLow'] != null) {
      targetLow = (raw['targetLow'] as num).toDouble();
    }
    if (raw['targetHigh'] != null) {
      targetHigh = (raw['targetHigh'] as num).toDouble();
    }
    if (raw['urgentLowThreshold'] != null) {
      urgentLowThreshold = (raw['urgentLowThreshold'] as num).toDouble();
    }
    if (raw['urgentHighThreshold'] != null) {
      urgentHighThreshold = (raw['urgentHighThreshold'] as num).toDouble();
    }
    if (raw['criticalGlucoseAlertsEnabled'] != null) {
      criticalAlerts = raw['criticalGlucoseAlertsEnabled'] == true;
    }
    if (raw['pushNotificationsEnabled'] != null) {
      pushNotifications = raw['pushNotificationsEnabled'] == true;
    }
    await persistLocalGlucoseThresholds();
    debugPrint(
      '[Auth] thresholds low=$targetLow high=$targetHigh '
      'urgentLow=$urgentLowThreshold urgentHigh=$urgentHighThreshold',
    );
  }

  @override
  Future<void> restoreLocalGlucoseThresholds() async {
    final t = await GlucoseThresholdsStore.instance.load(
      accountId: userEmail,
    );
    if (t == null) return;
    if (t['targetLow'] != null) {
      targetLow = (t['targetLow'] as num).toDouble();
    }
    if (t['targetHigh'] != null) {
      targetHigh = (t['targetHigh'] as num).toDouble();
    }
    if (t['urgentLowThreshold'] != null) {
      urgentLowThreshold = (t['urgentLowThreshold'] as num).toDouble();
    }
    if (t['urgentHighThreshold'] != null) {
      urgentHighThreshold = (t['urgentHighThreshold'] as num).toDouble();
    }
    if (t['criticalGlucoseAlertsEnabled'] != null) {
      criticalAlerts = t['criticalGlucoseAlertsEnabled'] == true;
    }
    if (t['pushNotificationsEnabled'] != null) {
      pushNotifications = t['pushNotificationsEnabled'] == true;
    }
    debugPrint(
      '[Auth] offline thresholds restored low=$targetLow high=$targetHigh',
    );
  }

  @override
  Future<void> persistLocalGlucoseThresholds() async {
    await GlucoseThresholdsStore.instance.save(
      accountId: userEmail,
      thresholds: {
        'targetLow': targetLow,
        'targetHigh': targetHigh,
        'urgentLowThreshold': urgentLowThreshold,
        'urgentHighThreshold': urgentHighThreshold,
        'criticalGlucoseAlertsEnabled': criticalAlerts,
        'pushNotificationsEnabled': pushNotifications,
      },
    );
  }
  Future<void> _seedMeFromAuthUser(Map? userMap) async {
    if (userMap is! Map) return;
    final seed = <String, dynamic>{
      'id': userMap['id'],
      'fullName': userMap['fullName'],
      'email': userMap['email'],
      'authProvider': userMap['authProvider'],
      'hasPassword': userMap['hasPassword'] == true,
      'emailVerified': userMap['emailVerified'] == true,
      'isActive': userMap['isActive'] != false,
      'profileCompleted': userMap['profileCompleted'] == true,
      'preferredGlucoseUnit': userMap['preferredGlucoseUnit'],
      'referralCode': userMap['referralCode'],
      'profilePictureUrl': userMap['profilePictureUrl'],
      'hasCustomProfilePicture': userMap['hasCustomProfilePicture'] == true,
    };
    await MeStore.merge(seed);
    await _applyMeData(seed, persist: false);
  }
  Future<void> saveProfile({
    required String name,
    String? phone,
    String? dob,
    String? selectedGender,
    String? unit,
    String? lang,
  }) async {
    await _run(() async {
      final res = await api.updateProfile(
        fullName: name,
        phoneNumber: phone,
        dateOfBirth: dob,
        gender: selectedGender,
        preferredGlucoseUnit: unit ?? preferredGlucoseUnit,
        language: lang ?? language,
      );
      fullName = res['fullName'] ?? name;
      phoneNumber = res['phoneNumber'] ?? phone ?? '';
      dateOfBirth = DeviceTime.dateOfBirthOnly(
        res['dateOfBirth'] ?? dob ?? dateOfBirth,
      );
      gender = res['gender']?.toString() ?? selectedGender ?? gender;
      preferredGlucoseUnit =
          res['preferredGlucoseUnit'] ?? unit ?? preferredGlucoseUnit;
      language = res['language'] ?? lang ?? language;
      await _persistProfileCompleted(true);
      await MeStore.merge({
        'fullName': fullName,
        'phoneNumber': phoneNumber,
        'dateOfBirth': dateOfBirth,
        'gender': gender,
        'preferredGlucoseUnit': preferredGlucoseUnit,
        'language': language,
        'profileCompleted': true,
        'isActive': true,
      });
      _bumpSession();
    });
  }
  Future<void> uploadProfilePicture(
    List<int> bytes,
    String filename, {
    String contentType = 'image/jpeg',
  }) async {
    await _run(() async {
      final res = await api.uploadProfilePicture(
        bytes,
        filename,
        contentType: contentType,
      );
      final nested = res['profile'];
      final pic = res['profilePictureUrl']?.toString() ??
          (nested is Map ? nested['profilePictureUrl']?.toString() : null);
      final hasPic = res['hasProfilePicture'] == true ||
          (nested is Map && nested['hasProfilePicture'] == true) ||
          _looksLikeUploadedAvatar(pic);
      hasCustomProfilePicture = true;
      profilePictureUrl = hasPic
          ? resolveProfilePictureUrl(
              pic,
              version: DateTime.now().millisecondsSinceEpoch,
            )
          : null;
      notifyListeners();
    });
  }
  Future<void> saveLanguage(String newLanguage) async {
    await saveProfile(name: fullName, lang: newLanguage);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_language', newLanguage);
  }
  Future<void> setPreferences({
    bool? push,
    bool? critical,
    bool? sensor,
    bool? reminders,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (push != null) {
      pushNotifications = push;
      await prefs.setBool('pref_push', push);
    }
    if (critical != null) {
      criticalAlerts = critical;
      await prefs.setBool('pref_critical', critical);
    }
    if (sensor != null) {
      sensorAlerts = sensor;
      await prefs.setBool('pref_sensor_alerts', sensor);
    }
    if (reminders != null) {
      reportReminders = reminders;
      await prefs.setBool('pref_reminders', reminders);
    }
    notifyListeners();
    await _syncNotificationPrefs();
  }
  Future<void> _syncNotificationPrefs() async {
    if (!authenticated) return;
    try {
      if (fullName.trim().isNotEmpty) {
        await api.updateProfile(
          fullName: fullName,
          pushNotificationsEnabled: pushNotifications,
          criticalGlucoseAlertsEnabled: criticalAlerts,
        );
      }
      await NotificationService.instance.initialize(
        apiService: api,
        pushEnabled: pushNotifications,
      );
    } catch (e) {
      debugPrint('[AppController] Failed to sync notification prefs: $e');
    }
  }
  Future<void> login(String username, String password) async {
    await _run(() async {
      try {
        final res = await api.login(username.trim(), password);
        await _completeAuthenticatedSession(res, forceDeviceSetup: false);
      } on ApiException catch (e) {
        if (e.requiresEmailVerification) {
          pendingEmailVerification =
              e.verificationEmail ?? username.trim().toLowerCase();
          emailVerified = false;
          authenticated = false;
          _bumpSession();
          notifyListeners();
          return;
        }
        rethrow;
      }
    });
  }
  Future<void> _completeAuthenticatedSession(
    Map<String, dynamic> res, {
    required bool forceDeviceSetup,
  }) async {
    authenticated = true;
    pendingEmailVerification = null;
    error = null;
    final userMap = res['user'];
    if (userMap is Map) {
      final name = userMap['fullName']?.toString().trim();
      final email = userMap['email']?.toString().trim();
      if (name != null && name.isNotEmpty) fullName = name;
      if (email != null && email.isNotEmpty) userEmail = email;
      authProvider = userMap['authProvider']?.toString() ?? authProvider;
      hasPassword = userMap['hasPassword'] == true;
      emailVerified = userMap['emailVerified'] == true;
      await _persistProfileCompleted(userMap['profileCompleted'] == true);
      final code = userMap['referralCode']?.toString().trim();
      if (code != null && code.isNotEmpty) referralCode = code;
      preferredGlucoseUnit =
          userMap['preferredGlucoseUnit']?.toString() ?? preferredGlucoseUnit;
    } else {
      emailVerified = true;
    }
    // Never keep previous account's glucose on screen across login.
    history = [];
    latest = null;
    lastLiveAt = null;
    _clearHomeDisplayed();
    HomeRepository.instance.clear();
    // Prefer last local skip / binding so root can leave Login immediately.
    if (!forceDeviceSetup) {
      await _restoreDeviceSetupSkipped();
      // Account-scoped — do not inherit another user's device binding.
      _binding = await api.storedBinding(accountId: userEmail);
    } else {
      await _clearDeviceSetupSkipped();
      _binding = null;
    }
    // Seed me from auth payload, then one network refresh (login / create only).
    await _seedMeFromAuthUser(userMap is Map ? userMap : null);
    // Login returns sensorCooldown / sensorSession — persist + route cooldown vs Home.
    await applyAuthSensorCooldown(res);
    // Login returns glucoseThresholds — persist for offline local alerts.
    await applyAuthGlucoseThresholds(res);
    // Paint this account's last local Home reading immediately (no internet).
    unawaited(restoreLastReadingForHome());
    // Route away from Login now — device hydrate in background.
    _bumpSession();
    notifyListeners();
    unawaitedIsolated(
      'AppController.syncDeviceAfterAuth',
      () => _syncDeviceStateAfterAuth(forceSetup: forceDeviceSetup),
    );
    unawaitedIsolated('AppController.refreshMe', refreshMe);
    unawaited(_hydrateSecondary());
  }
  Future<void> verifyEmailCode(String email, String code) async {
    await _run(() async {
      final res = await api.verifyEmail(email: email.trim(), code: code.trim());
      await _completeAuthenticatedSession(res, forceDeviceSetup: true);
    });
  }
  Future<void> resendEmailVerificationCode(String email) async {
    await api.resendEmailVerification(email.trim());
  }
  void beginEmailVerification(String email) {
    pendingEmailVerification = email.trim().toLowerCase();
    authenticated = false;
    emailVerified = false;
    _bumpSession();
    notifyListeners();
  }
  void cancelEmailVerification() {
    pendingEmailVerification = null;
    _bumpSession();
    notifyListeners();
  }
  String get _googlePhotoPrefsKey {
    final email = userEmail.trim().toLowerCase();
    return email.isEmpty ? 'google_photo_url' : 'google_photo_url_$email';
  }
  Future<void> _cacheGooglePhoto(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    profilePictureUrl = trimmed;
    hasCustomProfilePicture = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_googlePhotoPrefsKey, trimmed);
    } catch (_) {}
  }
  Future<void> _restoreGooglePhotoIfNeeded() async {
    if (hasCustomProfilePicture) return;
    final current = profilePictureUrl?.trim() ?? '';
    if (current.isNotEmpty && _isExternalGooglePhoto(current)) return;
    if (current.isNotEmpty &&
        (current.startsWith('avatars/') ||
            current.contains('/api/Profile/picture'))) {
      return;
    }

    final provider = authProvider.toLowerCase();
    if (provider.isNotEmpty && provider != 'google') return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_googlePhotoPrefsKey)?.trim();
      if (cached != null && cached.isNotEmpty) {
        profilePictureUrl = cached;
        debugPrint('[Profile] restored Google photo from prefs');
        return;
      }
    } catch (_) {}

    final silent = await GoogleAuthService.currentPhotoUrl();
    if (silent != null && silent.isNotEmpty) {
      await _cacheGooglePhoto(silent);
      debugPrint('[Profile] restored Google photo from silent sign-in');
    }
  }
  Future<void> ensureGoogleProfilePhoto() async {
    if (hasCustomProfilePicture) return;
    final current = profilePictureUrl?.trim() ?? '';
    if (current.isNotEmpty && resolveProfilePictureUrl(current) != null) {
      return;
    }
    await _restoreGooglePhotoIfNeeded();
    if (profilePictureUrl != null && profilePictureUrl!.isNotEmpty) {
      notifyListeners();
    }
  }
  Future<void> googleLogin({
    required String idToken,
    String? fullName,
    String? email,
    String? photoUrl,
  }) async {
    await _run(() async {
      final googlePhoto = photoUrl?.trim();
      final res = await api.socialLogin(
        provider: 'Google',
        idToken: idToken,
        fullName: fullName,
        photoUrl: googlePhoto,
      );
      authProvider = 'Google';
      if (fullName != null && fullName.isNotEmpty) {
        this.fullName = fullName;
      }
      if (email != null && email.isNotEmpty) {
        userEmail = email;
      }
      final userMap = res['user'];
      if (userMap is Map) {
        final accountName = userMap['fullName']?.toString().trim();
        final accountEmail = userMap['email']?.toString().trim();
        if (accountName != null && accountName.isNotEmpty) {
          this.fullName = accountName;
        }
        if (accountEmail != null && accountEmail.isNotEmpty) {
          userEmail = accountEmail;
        }
        final code = userMap['referralCode']?.toString().trim();
        if (code != null && code.isNotEmpty) {
          referralCode = code;
        }
        authProvider = userMap['authProvider']?.toString() ?? 'Google';
        hasPassword = userMap['hasPassword'] == true;
        final apiPic = userMap['profilePictureUrl']?.toString().trim();
        if (apiPic != null && apiPic.isNotEmpty) {
          await _cacheGooglePhoto(apiPic);
        }
      }
      if (googlePhoto != null && googlePhoto.isNotEmpty) {
        await _cacheGooglePhoto(googlePhoto);
      }
      final isNewSocialUser = userMap is Map
          ? userMap['profileCompleted'] != true
          : false;
      // Same fast path as email login — do not await profile/device here.
      await _completeAuthenticatedSession(
        res,
        forceDeviceSetup: isNewSocialUser,
      );
      if (profilePictureUrl == null || profilePictureUrl!.isEmpty) {
        unawaited(_restoreGooglePhotoIfNeeded());
      }
    });
  }
  Future<void> register(
    String name,
    String email,
    String password, {
    String? phone,
    String? dob,
    String? selectedGender,
  }) async {
    await _run(() async {
      final res = await api.register(
        name.trim(),
        email.trim(),
        password,
        phoneNumber: phone,
        dateOfBirth: dob,
        gender: selectedGender,
      );
      fullName = name;
      userEmail = email.trim().toLowerCase();
      authProvider = 'Email';
      hasPassword = true;
      phoneNumber = phone ?? '';
      dateOfBirth = dob ?? '';
      gender = selectedGender ?? '';
      await _persistProfileCompleted(false);
      emailVerified = false;

      final requiresVerification = res['requiresEmailVerification'] == true ||
          res['accessToken'] == null ||
          '${res['accessToken']}'.isEmpty;
      if (requiresVerification) {
        pendingEmailVerification =
            (res['email']?.toString() ?? email).trim().toLowerCase();
        authenticated = false;
        _bumpSession();
        notifyListeners();
        return;
      }

      await _completeAuthenticatedSession(res, forceDeviceSetup: true);
    });
  }
  Future<Map<String, dynamic>> forgotPassword(String email) async {
    late Map<String, dynamic> result;
    await _run(() async {
      result = await api.forgotPassword(email.trim());
    });
    return result;
  }
  Future<String?> verifyResetCode(String email, String code) async {
    loading = true;
    error = null;
    _bumpBusy();
    notifyListeners();
    try {
      final res = await api.verifyResetCode(
        email: email.trim(),
        code: code.trim(),
      );
      return res['resetToken'] as String?;
    } catch (e) {
      error = '$e';
      rethrow;
    } finally {
      loading = false;
      _bumpBusy();
      notifyListeners();
    }
  }
  Future<void> resetPassword({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    await _run(() async {
      await api.resetPassword(
        email: email.trim(),
        token: token.trim(),
        newPassword: newPassword,
      );
    });
  }
  Future<void> changePassword(
    String? currentPassword,
    String newPassword,
  ) async {
    await _run(() async {
      await api.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      hasPassword = true;
    });
  }
  Future<void> deleteAccount() async {
    await _run(() async {
      await api.deleteAccount();
      authenticated = false;
      await MeStore.clear();
      wear = null;
      history = [];
      latest = null;
      _clearHomeDisplayed();
      _bumpSession();
    });
  }
  Future<void> logout() async {
    await _run(() async {
      await api.logout();
      // Drop cached Google session so the next Google button shows account picker.
      try {
        await GoogleAuthService.signOut();
      } catch (_) {}
      try {
        await RealtimeHubService.instance.disconnect();
      } catch (_) {}
      authenticated = false;
      pendingEmailVerification = null;
      emailVerified = false;
      await _persistProfileCompleted(false);
      await MeStore.clear();
      profilePictureUrl = null;
      wear = null;
      history = [];
      latest = null;
      lastLiveAt = null;
      _clearHomeDisplayed();
      deviceStatus = null;
      // Keep warmup prefs + scheduled "app is ready" notification so the
      // 2h wall-clock timer continues across logout / login.
      activeSensor = null;
      activeDevice = null;
      activeSensorSession = null;
      _binding = null;
      alerts = [];
      alertsHasMore = false;
      alertsPage = 1;
      family = null;
      familyMembers = [];
      _stopFamilyAlertPolling();
      await _clearDeviceSetupSkipped();
      _homeDisplayTimer?.cancel();
      _homeDisplayTimer = null;
      _connectionHoldTimer?.cancel();
      _connectionHoldTimer = null;
      _uiNotifyTimer?.cancel();
      _uiNotifyTimer = null;
      _uploadQueueTimer?.cancel();
      _uploadQueueTimer = null;
      _uploadRetryTimer?.cancel();
      _uploadRetryTimer = null;
      await _clearUploadQueue();
      HomeRepository.instance.clear();
      AxiosInstance.warmupNetworkLock = false;
      // Keep backend_device_id / backend_sensor_id so login can restore the
      // paired sensor offline and auto-reconnect without waiting on API.
      // Never permanently unpair on logout — soft-disconnect BLE only.
      try {
        await CgmSdk.disconnect();
      } catch (_) {}
      unawaited(
        NotificationService.instance.cancelBluetoothInterruptedNotification(),
      );
      _bumpSession();
      _bumpTelemetry();
    });
  }
  void clearError() {
    error = null;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) async {
    // Use busy depth only — never flip [loading] (that re-shows SplashView).
    error = null;
    _busyDepth++;
    _bumpBusy();
    notifyListeners();
    try {
      await action();
    } catch (e, stack) {
      reportAppError('AppController._run', e, stack);
      if (e is ApiException) {
        error = e.statusCode == 503 || e.isQueueBusy
            ? 'Server is waking up. Try again in a moment.'
            : e.message;
      } else {
        final raw = '$e'.toLowerCase();
        error = raw.contains('socket') ||
                raw.contains('host lookup') ||
                raw.contains('network') ||
                raw.contains('connection') ||
                raw.contains('timeout')
            ? ApiException.networkMessageFor(e)
            : 'Something went wrong. Please try again.';
      }
      rethrow;
    } finally {
      _busyDepth = (_busyDepth - 1).clamp(0, 1 << 20);
      _bumpBusy();
      notifyListeners();
    }
  }

  Future<T> withBusy<T>(Future<T> Function() action) async {
    _busyDepth++;
    _bumpBusy();
    try {
      return await action();
    } finally {
      _busyDepth = (_busyDepth - 1).clamp(0, 1 << 20);
      _bumpBusy();
    }
  }
}
