import '../../api/endpoints.dart';

/// Path aliases for [ApiService] — all definitions live in [Endpoints].
///
/// Prefer `Endpoints.login.path` / `Endpoints.*` when adding new calls.
class ApiRoutes {
  const ApiRoutes._();

  // Health
  static String get health => Endpoints.health.path;
  static String get healthLive => Endpoints.healthLive.path;
  static String get healthReady => Endpoints.healthReady.path;

  // Auth
  static String get authLogin => Endpoints.login.path;
  static String get authRegister => Endpoints.register.path;
  static String get authSocial => Endpoints.social.path;
  static String get authRefreshToken => Endpoints.refreshToken.path;
  static String get authVerifyEmail => Endpoints.verifyEmail.path;
  static String get authResendVerification => Endpoints.resendVerification.path;
  static String get authForgotPassword => Endpoints.forgotPassword.path;
  static String get authVerifyResetCode => Endpoints.verifyResetCode.path;
  static String get authResetPassword => Endpoints.resetPassword.path;
  static String get authChangePassword => Endpoints.changePassword.path;
  static String get authLogout => Endpoints.logout.path;
  static String get authLogoutAll => Endpoints.logoutAll.path;
  static String get authAccount => Endpoints.deleteAccount.path;

  // Profile
  static String get profile => Endpoints.profileGet.path;
  static String get profilePicture => Endpoints.profilePictureGet.path;
  static String get dietAssistantChat => Endpoints.dietAssistantChat.path;

  // Devices
  static String get devices => Endpoints.devicesList.path;
  static String get devicesRegister => Endpoints.devicesRegister.path;
  static String deviceById(int id) => Endpoints.deviceById(id).path;
  static String deviceStatus(int id) => Endpoints.deviceStatus(id).path;

  // Sensors
  static String get sensorsStart => Endpoints.sensorsStart.path;
  static String get sensorsActive => Endpoints.sensorsActive.path;
  static String get sensorsStop => Endpoints.sensorsStop.path;
  static String get sensorsCalibrate => Endpoints.sensorsCalibrate.path;
  static String get sensorActivate => Endpoints.sensorActivate.path;
  static String get sensorSession => Endpoints.sensorSession.path;
  static String get sensorReady => Endpoints.sensorReady.path;
  static String get sensorUnpairOtp => Endpoints.sensorUnpairOtp.path;
  static String get sensorUnpair => Endpoints.sensorUnpair.path;

  // Glucose
  static String get glucoseSyncBulk => Endpoints.glucoseSyncBulk.path;
  static String get glucoseMeasurement => Endpoints.glucoseMeasurement.path;
  static String get glucoseHistory => Endpoints.glucoseHistory.path;
  static String get glucoseSummary => Endpoints.glucoseSummary.path;
  static String get glucoseLatest => Endpoints.glucoseLatest.path;

  // Alerts
  static String get alerts => Endpoints.alertsList.path;
  static String alertRead(int id) => Endpoints.alertRead(id).path;
  static String get alertsHistory => Endpoints.alertsClearHistory.path;
  static String get alertRules => Endpoints.alertRulesList.path;
  static String alertRuleById(int id) => Endpoints.alertRuleUpdate(id).path;

  // Reports
  static String get reportsDetailed => Endpoints.reportsDetailed.path;
  static String get reportsAgp => Endpoints.reportsAgp.path;
  static String get reportsOvernight => Endpoints.reportsOvernight.path;

  // Family
  static String get family => Endpoints.familyGet.path;
  static String get familyMembers => Endpoints.familyMembers.path;
  static String get familyCreate => Endpoints.familyCreate.path;
  static String get familyJoin => Endpoints.familyJoin.path;
  static String get familyLeave => Endpoints.familyLeave.path;
  static String get familyThresholds => Endpoints.familyThresholds.path;
  static String get familyWeeklyReport => Endpoints.familyWeeklyReport.path;
  static String get familyNotify => Endpoints.familyNotify.path;
  static String familyMember(int memberId) =>
      Endpoints.familyMemberDelete(memberId).path;
  static String familyMemberRole(int memberId) =>
      Endpoints.familyMemberRole(memberId).path;
  static String familyMemberAlerts(int memberUserId) =>
      Endpoints.familyMemberAlerts(memberUserId).path;
  static String familyMemberReportSummary(int memberUserId) =>
      Endpoints.familyMemberReportSummary(memberUserId).path;

  // Notifications
  static String get notificationEndpoints =>
      Endpoints.notificationEndpoints.path;
  static String get notificationEndpointsStatus =>
      Endpoints.notificationEndpointsStatus.path;
  static String notificationEndpointById(int id) =>
      Endpoints.notificationEndpointDelete(id).path;

  // Legacy
  static String get appVersionLatest => Endpoints.appVersionLatest.path;
  static String get articles => Endpoints.articles.path;
  static String get dictionariesFoods => Endpoints.dictionariesFoods.path;
  static String get dictionariesInsulins => Endpoints.dictionariesInsulins.path;
  static String get dictionariesMoods => Endpoints.dictionariesMoods.path;
  static String get deviceHardwareLog => Endpoints.deviceHardwareLog.path;

  // Wellness
  static String get wellnessReminders => Endpoints.wellnessRemindersGet.path;
  static String get wellnessReminderSchedules =>
      Endpoints.wellnessReminderSchedulesPost.path;
  static String wellnessReminderSchedule(int id) =>
      Endpoints.wellnessReminderSchedulePatch(id).path;
  static String get wellnessToday => Endpoints.wellnessToday.path;
  static String get wellnessMeals => Endpoints.wellnessMeals.path;
  static String wellnessMeal(int id) => Endpoints.wellnessMealPatch(id).path;
  static String wellnessMealGlucose(int id) =>
      Endpoints.wellnessMealGlucose(id).path;
  static String get wellnessWater => Endpoints.wellnessWater.path;
  static String wellnessWaterById(int id) =>
      Endpoints.wellnessWaterDelete(id).path;
  static String get wellnessActivities => Endpoints.wellnessActivities.path;
  static String wellnessActivity(int id) =>
      Endpoints.wellnessActivityDelete(id).path;

  // Realtime
  static String get glucoseHub => Endpoints.glucoseHub.path;

  // Home
  static String get homeDashboard => Endpoints.homeDashboard.path;
}
