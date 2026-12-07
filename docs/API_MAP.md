# API map — screens → ApiService → endpoints

Endpoint catalog: `lib/api/endpoints.dart` (aliased by `lib/core/constants/api_routes.dart`).  
HTTP implementation: `lib/services/api_service.dart` + domain mixins in `lib/api/pages/*_api.dart`.  
Per-screen **endpoint maps**: `lib/api/pages/*.dart` without `_api` suffix (e.g. `HomeApis`).

## Auth

| Screen | ApiService | Endpoint |
|--------|------------|----------|
| Login | `login`, `socialLogin` | `POST api/Auth/login`, `POST api/Auth/social` |
| Signup | `register` | `POST api/Auth/register` |
| Email verification | `verifyEmail`, `resendEmailVerification` | `POST api/Auth/verify-email`, `resend-verification` |
| Forgot password | `forgotPassword`, `verifyResetCode`, `resetPassword` | forgot / verify-reset / reset-password |
| Privacy / profile | `changePassword`, `logout`, `deleteAccount` | change-password, logout, `DELETE api/Auth/account` |

Session helpers: `restoreSession`, `restoreTokensOnly` (local + refresh via `AxiosInstance`).

## Home

| Operation | ApiService | Endpoint |
|-----------|------------|----------|
| History / chart | `getGlucoseHistory`, `getGlucoseSummary`, `getLatestGlucose` | `api/Glucose/history`, `summary`, `latest` |
| Live upload | `uploadGlucose`, `saveMeasurement` | `sync-bulk`, `measurement` |
| Sensor status | `getActiveSensor`, `getSensorSession`, `markSensorSessionReady` | Sensors + `api/sensor/*` |
| Reminders strip | `getWellnessToday`, reminders | `api/wellness/today`, reminders |
| Realtime | `RealtimeHubService` (not ApiService) | `WS hubs/glucose` |

## Device setup / Linked device / Sensor

| Operation | ApiService | Endpoint |
|-----------|------------|----------|
| Activate / bind | `activateDevice`, `registerDevice`, `startSensor`, `activateSensorSession` | Devices + Sensors + `api/sensor/activate` |
| Session | `getSensorSession`, `markSensorSessionReady` | `api/sensor/session`, `ready` |
| Permanent unpair | `permanentlyUnpairSensor` | `POST api/sensor/unpair` |
| Stop / deactivate | `stopSensor`, `deactivateDevice` | Sensors stop + Devices delete |
| Local cache | `storedBinding`, `cacheBinding`, `clearBackendBinding` | FlutterSecureStorage |

## History / Reports

| Screen | ApiService | Endpoint |
|--------|------------|----------|
| History | `getGlucoseHistory`, `getGlucoseSummary` | Glucose history/summary |
| Reports | `getDetailedReport`, `getAgpReport`, `getOvernightReport` | `api/Reports/*` (legacy flags apply) |
| PDF | `ReportPdfService` | local generation |

## Alerts

| Operation | ApiService | Endpoint |
|-----------|------------|----------|
| Inbox | `getAlertsPage` / `getAlerts`, `markAlertRead`, `clearAlertHistory` | `api/Alerts` |
| Rules | `getAlertRules`, `saveAlertRule` | `api/alert-rules` |

## Profile / Family / Diet / Sleep / Notifications prefs

| Screen | ApiService | Endpoint |
|--------|------------|----------|
| Profile / Personal info | `getProfile`, `updateProfile`, `uploadProfilePicture` | `api/Profile`, picture |
| Family circle | `getFamily*`, `createFamily`, `joinFamily`, … | `api/Family/*` |
| Diet assistant | `askDietAssistant` | `api/DietAssistant/chat` |
| Sleep / notif prefs | `updateProfile` fields | `PUT api/Profile` |
| Push token | `registerPushNotificationToken` | `api/notification-endpoints` |

## Wellness

| Screen | ApiService | Endpoint |
|--------|------------|----------|
| Reminder settings | `get/updateWellnessReminders`, meal schedules CRUD | `api/wellness/reminders`, `reminder-schedules` |
| Meals / water / activities | create/get/update/delete* | `api/wellness/meals|water|activities` |
| Today / meal glucose | `getWellnessToday`, `getMealGlucose` | today, meal-glucose |

## System / other

| Operation | ApiService | Endpoint |
|-----------|------------|----------|
| App version | `getLatestAppVersion` | `api/AppVersion/latest` |
| Hardware log | `logPhoneHardware` | `api/DeviceHardware/log` |
| Dictionaries / articles | `getArticles`, `get*Dictionary` | Articles / Dictionaries |

## HTTP stack (single client)

- `AxiosInstance` — base URL, token persist/refresh, shared `http.Client`
- `ApiService._send` — authenticated requests, 401 refresh, queue/rate-limit retry
- Do not create a second HTTP client for page modules
