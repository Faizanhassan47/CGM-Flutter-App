import 'api_endpoint.dart';

/// Single source of truth: every Circle CGM route + endpoint catalog.
///
/// Use `.path` for HTTP calls, or import [ApiRoutes] which aliases these paths.
///
/// ```dart
/// import 'package:aima_cgm/api/endpoints.dart';
/// Endpoints.login.path;     // api/Auth/login
/// Endpoints.login.method;   // POST
/// ```
abstract final class Endpoints {
  Endpoints._();

  // ---------------------------------------------------------------------------
  // Health
  // ---------------------------------------------------------------------------
  static const health = ApiEndpoint(
    method: 'GET',
    path: 'health',
    purpose: 'Service OK',
  );
  static const healthLive = ApiEndpoint(
    method: 'GET',
    path: 'health/live',
    purpose: 'Liveness probe',
  );
  static const healthReady = ApiEndpoint(
    method: 'GET',
    path: 'health/ready',
    purpose: 'Readiness + DB ping',
  );

  // ---------------------------------------------------------------------------
  // Auth
  // ---------------------------------------------------------------------------
  static const login = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/login',
    purpose: 'Email + password sign-in',
  );
  static const register = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/register',
    purpose: 'Start signup / send OTP',
  );
  static const social = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/social',
    purpose: 'Google Sign-In (idToken)',
  );
  static const refreshToken = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/refresh-token',
    purpose: 'Silent JWT refresh (auto on 401)',
  );
  static const verifyEmail = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/verify-email',
    purpose: 'Confirm email OTP',
  );
  static const resendVerification = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/resend-verification',
    purpose: 'Resend email OTP',
  );
  static const forgotPassword = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/forgot-password',
    purpose: 'Send password-reset code',
  );
  static const verifyResetCode = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/verify-reset-code',
    purpose: 'Validate reset code',
  );
  static const resetPassword = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/reset-password',
    purpose: 'Set new password',
  );
  static const changePassword = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/change-password',
    purpose: 'Change password while logged in',
  );
  static const logout = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/logout',
    purpose: 'Sign out / invalidate sessions',
  );
  static const logoutAll = ApiEndpoint(
    method: 'POST',
    path: 'api/Auth/logout-all',
    purpose: 'Invalidate all sessions',
  );
  static const deleteAccount = ApiEndpoint(
    method: 'DELETE',
    path: 'api/Auth/account',
    purpose: 'Soft-delete account',
  );

  // ---------------------------------------------------------------------------
  // Profile / Me
  // ---------------------------------------------------------------------------
  /// Current-user ("me") snapshot. Cached locally after login; re-fetch only
  /// from Profile / Family / Patient Profile Setup screens.
  static const me = ApiEndpoint(
    method: 'GET',
    path: 'api/Profile',
    purpose: 'Load me (current user) profile — cache after login',
  );
  static const profileGet = me;
  static const profilePut = ApiEndpoint(
    method: 'PUT',
    path: 'api/Profile',
    purpose: 'Update profile / prefs / targets',
  );
  static const profilePictureGet = ApiEndpoint(
    method: 'GET',
    path: 'api/Profile/picture',
    purpose: 'Avatar URL',
  );
  static const profilePicturePost = ApiEndpoint(
    method: 'POST',
    path: 'api/Profile/picture',
    purpose: 'Upload avatar',
  );
  static const dietAssistantChat = ApiEndpoint(
    method: 'POST',
    path: 'api/DietAssistant/chat',
    purpose: 'Diet Q&A chat',
    worksOnNewNode: false,
  );

  // ---------------------------------------------------------------------------
  // Devices
  // ---------------------------------------------------------------------------
  static const devicesList = ApiEndpoint(
    method: 'GET',
    path: 'api/Devices',
    purpose: 'List CGM devices',
  );
  static const devicesRegister = ApiEndpoint(
    method: 'POST',
    path: 'api/Devices/register',
    purpose: 'Register / bind transmitter',
  );
  static ApiEndpoint deviceById(int id) => ApiEndpoint(
        method: 'GET',
        path: 'api/Devices/$id',
        purpose: 'Device details (includes createdAt)',
      );
  static ApiEndpoint deviceStatus(int id) => ApiEndpoint(
        method: 'PUT',
        path: 'api/Devices/$id/status',
        purpose: 'Update connection status',
      );
  static ApiEndpoint deviceDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/Devices/$id',
        purpose: 'Soft-remove device',
      );

  // ---------------------------------------------------------------------------
  // Sensors
  // ---------------------------------------------------------------------------
  static const sensorsActive = ApiEndpoint(
    method: 'GET',
    path: 'api/Sensors/active',
    purpose: 'Active sensor + session',
  );
  static const sensorsStart = ApiEndpoint(
    method: 'POST',
    path: 'api/Sensors/start',
    purpose: 'Start sensor wear',
  );
  static const sensorsStop = ApiEndpoint(
    method: 'POST',
    path: 'api/Sensors/stop',
    purpose: 'Stop sensor',
  );
  static const sensorsCalibrate = ApiEndpoint(
    method: 'POST',
    path: 'api/Sensors/calibrate',
    purpose: 'Calibration stub',
  );
  static const sensorActivate = ApiEndpoint(
    method: 'POST',
    path: 'api/sensor/activate',
    purpose: 'Create / reuse sensor_sessions',
  );
  static const sensorSession = ApiEndpoint(
    method: 'GET',
    path: 'api/sensor/session',
    purpose: 'Current warm-up session',
  );
  static const sensorReady = ApiEndpoint(
    method: 'POST',
    path: 'api/sensor/ready',
    purpose: 'Mark session active after BLE ready',
  );
  static const sensorUnpairOtp = ApiEndpoint(
    method: 'POST',
    path: 'api/sensor/unpair-otp',
    purpose: 'Legacy email OTP for unpair (optional; app no longer requires it)',
    worksOnNewNode: true,
  );
  static const sensorUnpair = ApiEndpoint(
    method: 'POST',
    path: 'api/sensor/unpair',
    purpose: 'Permanent sensor removal after acknowledgements + typed UNPAIR',
  );

  // ---------------------------------------------------------------------------
  // Glucose
  // ---------------------------------------------------------------------------
  static const glucoseMeasurement = ApiEndpoint(
    method: 'POST',
    path: 'api/Glucose/measurement',
    purpose: 'Upload one reading',
  );
  static const glucoseSyncBulk = ApiEndpoint(
    method: 'POST',
    path: 'api/Glucose/sync-bulk',
    purpose: 'Bulk upload (up to 500)',
  );
  static const glucoseHistory = ApiEndpoint(
    method: 'GET',
    path: 'api/Glucose/history',
    purpose: 'Paginated history (pageSize 50, load more)',
  );
  static const glucoseSummary = ApiEndpoint(
    method: 'GET',
    path: 'api/Glucose/summary',
    purpose: 'Range aggregates / TIR',
  );
  static const glucoseLatest = ApiEndpoint(
    method: 'GET',
    path: 'api/Glucose/latest',
    purpose: 'Latest reading',
  );

  // ---------------------------------------------------------------------------
  // Alerts
  // ---------------------------------------------------------------------------
  static const alertsList = ApiEndpoint(
    method: 'GET',
    path: 'api/Alerts',
    purpose: 'Alert inbox',
  );
  static ApiEndpoint alertRead(int id) => ApiEndpoint(
        method: 'PUT',
        path: 'api/Alerts/$id/read',
        purpose: 'Mark alert read',
      );
  static const alertsClearHistory = ApiEndpoint(
    method: 'DELETE',
    path: 'api/Alerts/history',
    purpose: 'Clear alert history',
  );
  static const alertRulesList = ApiEndpoint(
    method: 'GET',
    path: 'api/alert-rules',
    purpose: 'List alert rules',
  );
  static const alertRulesCreate = ApiEndpoint(
    method: 'POST',
    path: 'api/alert-rules',
    purpose: 'Create alert rule',
  );
  static ApiEndpoint alertRuleUpdate(int id) => ApiEndpoint(
        method: 'PUT',
        path: 'api/alert-rules/$id',
        purpose: 'Update alert rule',
      );
  static ApiEndpoint alertRuleDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/alert-rules/$id',
        purpose: 'Delete alert rule',
      );

  // ---------------------------------------------------------------------------
  // Reports (may 404 on New_node)
  // ---------------------------------------------------------------------------
  static const reportsDetailed = ApiEndpoint(
    method: 'GET',
    path: 'api/Reports/detailed',
    purpose: 'Detailed clinical report',
    worksOnNewNode: false,
  );
  static const reportsAgp = ApiEndpoint(
    method: 'GET',
    path: 'api/Reports/agp',
    purpose: 'AGP report',
    worksOnNewNode: false,
  );
  static const reportsOvernight = ApiEndpoint(
    method: 'GET',
    path: 'api/Reports/overnight',
    purpose: 'Overnight report',
    worksOnNewNode: false,
  );

  // ---------------------------------------------------------------------------
  // Family
  // ---------------------------------------------------------------------------
  static const familyGet = ApiEndpoint(
    method: 'GET',
    path: 'api/Family',
    purpose: 'Current family',
  );
  static const familyMembers = ApiEndpoint(
    method: 'GET',
    path: 'api/Family/members',
    purpose: 'Family members',
  );
  static const familyCreate = ApiEndpoint(
    method: 'POST',
    path: 'api/Family/create',
    purpose: 'Create circle',
  );
  static const familyJoin = ApiEndpoint(
    method: 'POST',
    path: 'api/Family/join',
    purpose: 'Join by referral code',
  );
  static const familyLeave = ApiEndpoint(
    method: 'POST',
    path: 'api/Family/leave',
    purpose: 'Leave family',
  );
  static const familyDelete = ApiEndpoint(
    method: 'DELETE',
    path: 'api/Family',
    purpose: 'Delete family (owner)',
  );
  static const familyThresholds = ApiEndpoint(
    method: 'PUT',
    path: 'api/Family/thresholds',
    purpose: 'Shared glucose thresholds',
  );
  static const familyWeeklyReport = ApiEndpoint(
    method: 'GET',
    path: 'api/Family/weekly-report',
    purpose: 'Family weekly report',
  );
  static const familyNotify = ApiEndpoint(
    method: 'POST',
    path: 'api/Family/notify',
    purpose: 'Manual family notify',
  );
  static ApiEndpoint familyMemberDelete(int memberId) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/Family/members/$memberId',
        purpose: 'Remove member',
      );
  static ApiEndpoint familyMemberRole(int memberId) => ApiEndpoint(
        method: 'PUT',
        path: 'api/Family/members/$memberId/role',
        purpose: 'Change member role',
      );
  static ApiEndpoint familyMemberAlerts(int userId) => ApiEndpoint(
        method: 'PUT',
        path: 'api/Family/members/$userId/alerts',
        purpose: 'Member alert prefs',
      );
  static ApiEndpoint familyMemberReportSummary(int userId) => ApiEndpoint(
        method: 'GET',
        path: 'api/Family/members/$userId/report-summary',
        purpose: 'Member report summary',
      );

  // ---------------------------------------------------------------------------
  // Wellness
  // ---------------------------------------------------------------------------
  static const wellnessRemindersGet = ApiEndpoint(
    method: 'GET',
    path: 'api/wellness/reminders',
    purpose: 'Reminder settings',
  );
  static const wellnessRemindersPut = ApiEndpoint(
    method: 'PUT',
    path: 'api/wellness/reminders',
    purpose: 'Save reminder settings',
  );
  static const wellnessReminderSchedulesPost = ApiEndpoint(
    method: 'POST',
    path: 'api/wellness/reminder-schedules',
    purpose: 'Add meal schedule',
  );
  static ApiEndpoint wellnessReminderSchedulePatch(int id) => ApiEndpoint(
        method: 'PATCH',
        path: 'api/wellness/reminder-schedules/$id',
        purpose: 'Update meal schedule',
      );
  static ApiEndpoint wellnessReminderScheduleDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/wellness/reminder-schedules/$id',
        purpose: 'Delete meal schedule',
      );
  static const wellnessToday = ApiEndpoint(
    method: 'GET',
    path: 'api/wellness/today',
    purpose: 'Today meal/water summary',
  );
  static const wellnessMeals = ApiEndpoint(
    method: 'GET',
    path: 'api/wellness/meals',
    purpose: 'List meals',
  );
  static const wellnessMealsPost = ApiEndpoint(
    method: 'POST',
    path: 'api/wellness/meals',
    purpose: 'Log meal',
  );
  static ApiEndpoint wellnessMealPatch(int id) => ApiEndpoint(
        method: 'PATCH',
        path: 'api/wellness/meals/$id',
        purpose: 'Update meal',
      );
  static ApiEndpoint wellnessMealDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/wellness/meals/$id',
        purpose: 'Delete meal',
      );
  static ApiEndpoint wellnessMealGlucose(int id) => ApiEndpoint(
        method: 'GET',
        path: 'api/wellness/meal-glucose/$id',
        purpose: 'Glucose around meal',
      );
  static const wellnessWater = ApiEndpoint(
    method: 'GET',
    path: 'api/wellness/water',
    purpose: 'List water',
  );
  static const wellnessWaterPost = ApiEndpoint(
    method: 'POST',
    path: 'api/wellness/water',
    purpose: 'Log water',
  );
  static ApiEndpoint wellnessWaterDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/wellness/water/$id',
        purpose: 'Delete water',
      );
  static const wellnessActivities = ApiEndpoint(
    method: 'GET',
    path: 'api/wellness/activities',
    purpose: 'List activities',
  );
  static const wellnessActivitiesPost = ApiEndpoint(
    method: 'POST',
    path: 'api/wellness/activities',
    purpose: 'Log activity',
  );
  static ApiEndpoint wellnessActivityDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/wellness/activities/$id',
        purpose: 'Delete activity',
      );

  // ---------------------------------------------------------------------------
  // Notifications / realtime
  // ---------------------------------------------------------------------------
  static const notificationEndpointsStatus = ApiEndpoint(
    method: 'GET',
    path: 'api/notification-endpoints/status',
    purpose: 'FCM status (public)',
  );
  static const notificationEndpointsList = ApiEndpoint(
    method: 'GET',
    path: 'api/notification-endpoints',
    purpose: 'List push endpoints',
  );
  static const notificationEndpoints = ApiEndpoint(
    method: 'POST',
    path: 'api/notification-endpoints',
    purpose: 'Register FCM push token',
  );
  static ApiEndpoint notificationEndpointDelete(int id) => ApiEndpoint(
        method: 'DELETE',
        path: 'api/notification-endpoints/$id',
        purpose: 'Remove push endpoint',
      );
  static const glucoseHub = ApiEndpoint(
    method: 'WS',
    path: 'hubs/glucose',
    purpose: 'Socket.IO live glucose / notifications',
  );

  // ---------------------------------------------------------------------------
  // Home dashboard (aggregated)
  // ---------------------------------------------------------------------------
  static const homeDashboard = ApiEndpoint(
    method: 'GET',
    path: 'api/home/dashboard',
    purpose: 'Aggregated Home: session + glucose + wellness',
  );

  // ---------------------------------------------------------------------------
  // Legacy (may 404 on New_node)
  // ---------------------------------------------------------------------------
  static const appVersionLatest = ApiEndpoint(
    method: 'GET',
    path: 'api/AppVersion/latest',
    purpose: 'App version check',
    worksOnNewNode: false,
  );
  static const articles = ApiEndpoint(
    method: 'GET',
    path: 'api/Articles',
    purpose: 'Articles list',
    worksOnNewNode: false,
  );
  static const dictionariesFoods = ApiEndpoint(
    method: 'GET',
    path: 'api/Dictionaries/foods',
    purpose: 'Foods dictionary',
    worksOnNewNode: false,
  );
  static const dictionariesInsulins = ApiEndpoint(
    method: 'GET',
    path: 'api/Dictionaries/insulins',
    purpose: 'Insulins dictionary',
    worksOnNewNode: false,
  );
  static const dictionariesMoods = ApiEndpoint(
    method: 'GET',
    path: 'api/Dictionaries/moods',
    purpose: 'Moods dictionary',
    worksOnNewNode: false,
  );
  static const deviceHardwareLog = ApiEndpoint(
    method: 'POST',
    path: 'api/DeviceHardware/log',
    purpose: 'Phone hardware log',
    worksOnNewNode: false,
  );

  /// Flat list of static (non-id) endpoints.
  static const List<ApiEndpoint> allStatic = [
    health,
    healthLive,
    healthReady,
    login,
    register,
    social,
    refreshToken,
    verifyEmail,
    resendVerification,
    forgotPassword,
    verifyResetCode,
    resetPassword,
    changePassword,
    logout,
    logoutAll,
    deleteAccount,
    profileGet,
    profilePut,
    profilePictureGet,
    profilePicturePost,
    dietAssistantChat,
    devicesList,
    devicesRegister,
    sensorsActive,
    sensorsStart,
    sensorsStop,
    sensorsCalibrate,
    sensorActivate,
    sensorSession,
    sensorReady,
    sensorUnpairOtp,
    sensorUnpair,
    glucoseMeasurement,
    glucoseSyncBulk,
    glucoseHistory,
    glucoseSummary,
    glucoseLatest,
    alertsList,
    alertsClearHistory,
    alertRulesList,
    alertRulesCreate,
    reportsDetailed,
    reportsAgp,
    reportsOvernight,
    familyGet,
    familyMembers,
    familyCreate,
    familyJoin,
    familyLeave,
    familyDelete,
    familyThresholds,
    familyWeeklyReport,
    familyNotify,
    wellnessRemindersGet,
    wellnessRemindersPut,
    wellnessReminderSchedulesPost,
    wellnessToday,
    wellnessMeals,
    wellnessMealsPost,
    wellnessWater,
    wellnessWaterPost,
    wellnessActivities,
    wellnessActivitiesPost,
    notificationEndpointsStatus,
    notificationEndpointsList,
    notificationEndpoints,
    glucoseHub,
    homeDashboard,
    appVersionLatest,
    articles,
    dictionariesFoods,
    dictionariesInsulins,
    dictionariesMoods,
    deviceHardwareLog,
  ];

  static List<ApiEndpoint> get workingOnNewNode =>
      allStatic.where((e) => e.worksOnNewNode).toList();
}
