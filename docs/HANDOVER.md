# Developer handover — Circle CGM Flutter

## Quick start

See [README.md](../README.md). Docs in this folder:

- [FILE_STRUCTURE.md](FILE_STRUCTURE.md)
- [API_MAP.md](API_MAP.md)
- [FUNCTION_MAP.md](FUNCTION_MAP.md)
- [CGM_FLOW.md](CGM_FLOW.md)
- [PERFORMANCE.md](PERFORMANCE.md)
- [DELIVERABLES.md](DELIVERABLES.md)

## Architecture in one paragraph

UI screens (under `features/` or `screens/`) receive a single `AppController` (`ChangeNotifier`). Controllers call `ApiService` / stores / `CgmSdk`. Endpoint paths live in `lib/api/endpoints.dart`. Do not add a second HTTP client or BLE manager.

## Per-page index

### Auth

| Item | Location |
|------|----------|
| Screens | `features/auth/presentation/*` |
| Logic | `features/auth/logic/auth_logic.dart` |
| Google | `features/auth/data/google_auth_service.dart` |
| API map | `api/pages/login.dart`, `signup.dart`, `forgot_password.dart`, `email_verification.dart` |
| Controller | `AppController` auth methods |
| Storage | FlutterSecureStorage tokens via `AxiosInstance` / `MeStore` |

### Home

| Item | Location |
|------|----------|
| Screen | `features/home/presentation/home_screen.dart` |
| Widgets | `presentation/widgets/` (chart, gauge, warmup, waiting, reminders) |
| Logic / data | `features/home/logic`, `features/home/data/sensor_session_store.dart` |
| API map | `api/pages/home.dart` |
| Services | upload queue, realtime hub, BT guard, notification service |
| Models | glucose samples via SDK + history maps |

### History / Alerts / Reports

| Page | Screen (current) | API map |
|------|------------------|---------|
| History | `features/history/presentation/history_screen.dart` | `api/pages/history.dart` |
| Alerts | `features/alerts/presentation/*` | `api/pages/alerts.dart` |
| Reports | `features/reports/presentation/reports_screen.dart` | `api/pages/reports.dart` + `ReportPdfService` |

### Profile cluster

| Page | Screen | API map / notes |
|------|--------|-----------------|
| Profile | `features/profile/presentation/profile_screen.dart` | `profile.dart`, `me.dart` |
| Personal info | `…/personal_info_screen.dart` | `personal_info.dart` |
| Linked device | `…/linked_device_screen.dart` | `linked_device.dart` + unpair guard |
| Family | `…/family_circle_screen.dart` | `family.dart` |
| Diet / sleep / notifs | respective profile screens | diet_assistant, sleep_monitoring, notification_preferences |
| Privacy dialog | `…/privacy_security_dialog.dart` | `privacy_security.dart` |

### Wellness

| Page | Screen | API map |
|------|--------|---------|
| Hub | `features/wellness/presentation/wellness_screen.dart` | `wellness.dart` |
| Meals / water / activities / history / reminder settings | matching wellness screens | meal_reminders, water_reminders, daily_activities, wellness_history, reminder_settings |

### Onboarding / shell

| Page | Screen |
|------|--------|
| Welcome / device setup / pairing / patient profile / gates | `features/onboarding/presentation/*` |
| Main shell tabs | `features/shell/presentation/main_shell.dart` |
| App update gate | `features/shell/presentation/app_update_gate.dart` |

## Shared UI

`lib/core/widgets/` — charts, dialogs (BT interrupted, sensor unpair), buttons, loaders, brand header. Page-specific widgets stay in the feature folder.

## Safety checklist for new work

1. No permanent unpair on lifecycle/logout/reconnect.
2. Reuse `CgmSdk` and existing guards.
3. Cap in-memory glucose history; prefer `telemetryRevision` for live UI.
4. Keep API contracts and UI appearance unchanged unless product asks otherwise.
