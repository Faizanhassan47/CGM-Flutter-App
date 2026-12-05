# Flutter frontend file structure

Paths relative to `Floter new app/`.

## Current layout (post reorg)

```
lib/
  main.dart, app.dart
  api/
    api.dart, api_endpoint.dart, axios_instance.dart, endpoints.dart
    pages/
      # Endpoint maps (HomeApis, LoginApis, …)
      login.dart, home.dart, history.dart, … pages.dart
      # HTTP call mixins (part of services/api_service.dart)
      auth_api.dart, profile_api.dart, sensor_api.dart, glucose_api.dart,
      alerts_api.dart, reports_api.dart, family_api.dart, wellness_api.dart,
      notifications_api.dart, system_api.dart
  core/
    constants/   app_config, app_routes, api_routes
    theme/, utils/ (app_log, ui_perf, navigation, …), widgets/
  features/
    auth/         data | logic | presentation
    home/         data | logic | presentation | presentation/widgets
    history/presentation/
    alerts/presentation/
    profile/presentation/
    reports/presentation/
    wellness/presentation/
    onboarding/presentation/
    shell/presentation/   main_shell, app_update_gate
  services/
    api_service.dart, node_api.dart          # HTTP root (parts → api/pages)
    bluetooth/, sensor/, glucose/, notifications/, sync/, reports/, system/
    *_shim.dart at old filenames → export domain impl
  state/
    app_controller.dart                     # facade + AppControllerBase
    auth_session_controller.dart            # mixins (part of)
    sensor_session_controller.dart
    glucose_sync_controller.dart
    family_alerts_controller.dart
    wellness_controller.dart
packages/cgm_sdk/         # Vendor BLE + FGS — protocol untouched
android/, ios/
docs/                     # Handover set
```

## Old → new mapping

| Old | New |
|-----|-----|
| `screens/history/*` | `features/history/presentation/*` |
| `screens/alerts/*` | `features/alerts/presentation/*` |
| `screens/profile/*` | `features/profile/presentation/*` |
| `screens/reports/*` | `features/reports/presentation/*` |
| `screens/wellness/*` | `features/wellness/presentation/*` |
| `screens/onboarding/*` | `features/onboarding/presentation/*` |
| `screens/main_shell.dart` | `features/shell/presentation/main_shell.dart` |
| `screens/app_update_gate.dart` | `features/shell/presentation/app_update_gate.dart` |
| `services/bluetooth_connection_guard.dart` | `services/bluetooth/connection_guard.dart` (+ shim) |
| `services/sensor_unpair_guard.dart` | `services/sensor/unpair_guard.dart` (+ shim) |
| `services/glucose_upload_queue_store.dart` | `services/glucose/upload_queue_store.dart` (+ shim) |
| Home private widgets | `features/home/presentation/widgets/` |

## Native / entry points (not unused)

- `main.dart` — FGS port, FCM background handler, image cache caps, `CircleApp` lifecycle
- `BluetoothConnectionGuard` / `SensorUnpairGuard`
- `wellness_notification_actions.dart`
- `cgm_sdk` FGS + collection runner
