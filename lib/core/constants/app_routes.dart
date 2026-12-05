/// Named Flutter navigation routes registered in [CircleApp].
class AppRoutes {
  const AppRoutes._();

  // Auth / onboarding
  static const welcome = '/welcome';
  static const login = '/login';
  static const signup = '/signup';
  static const forgotPassword = '/forgot-password';
  static const emailVerification = '/email-verification';
  static const patientProfileSetup = '/patient-profile-setup';
  static const deviceOnboarding = '/device-onboarding';
  static const deviceSetup = '/device-setup';
  static const pairingGuide = '/pairing-guide';
  static const sensorWarmup = '/sensor-warmup';

  // Main
  static const home = '/home';
  static const history = '/history';
  static const alerts = '/alerts';
  static const reports = '/reports';

  // Profile
  static const profile = '/profile';
  static const personalInfo = '/profile/personal-info';
  static const linkedDevice = '/profile/linked-device';
  static const familyCircle = '/profile/family';
  static const dietAssistant = '/profile/diet-assistant';
  static const sleepMonitoring = '/profile/sleep';
  static const notificationPreferences = '/profile/notifications';

  // Wellness
  static const wellness = '/wellness';
  static const wellnessHistory = '/wellness/history';
  static const dailyActivities = '/wellness/activities';
  static const mealReminders = '/wellness/meals';
  static const waterReminders = '/wellness/water';
  static const reminderSettings = '/wellness/reminder-settings';
}
