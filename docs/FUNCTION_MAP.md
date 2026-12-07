# Function map — critical CGM and app paths

## AppController (`lib/state/app_controller.dart` + domain mixins)

Domain mixins (same library via `part`): `auth_session_controller.dart`, `sensor_session_controller.dart`, `glucose_sync_controller.dart`, `family_alerts_controller.dart`, `wellness_controller.dart`.

| Function / field | Responsibility | Typical callers |
|------------------|----------------|-----------------|
| `sessionRevision` | Auth/gate UI rebuilds without MainShell glucose churn | `CircleApp` |
| `telemetryRevision` | Live glucose / connection UI | Home, History |
| `busyRevision` | Global busy overlay | `AppBusyGate` |
| `initialize` | Bootstrap SDK, session, bindings | `main` / app start |
| `login` / `googleLogin` / `register` / `verifyEmailCode` / `logout` | Auth orchestration | Auth screens |
| `logout` | Clears session; **must not** permanent-unpair | Profile |
| `bindQr` / `scan` / `reconnectSensor` / `disconnectSensor` | BLE bind & soft disconnect | Device setup, Linked device, Home |
| `permanentlyUnpairSensor` | Only after `SensorUnpairGuard` confirms | Linked device / setup |
| `ensureBleBackgroundCollection` | Keep FGS / collection alive | Lifecycle pause/resume |
| `onAppResumed` | Flush queues, BT restore, wellness offline | `WidgetsBindingObserver` |
| `refreshLiveGlucose` / `refreshHistory` / `flushPendingUploads` | Glucose sync | Home pull-to-refresh, timers |
| `checkWarmupFinished` / warmup getters | Warm-up gate for Home display | Home |
| `loadFamily` / family mutators | Family circle | Family screen |
| `loadAlerts` / `markAlertAsRead` | Alerts inbox (+ wellness log merge) | Alerts |
| `dispose` | Cancel timers/subs, dispose notifiers | App teardown |

## ApiService (`lib/services/api_service.dart` + `lib/api/pages/*_api.dart`)

Domain HTTP mixins live under `api/pages/*_api.dart` (`part of` ApiService). Endpoint **maps** remain the non-`*_api` files in the same folder.

| Function | Responsibility |
|----------|----------------|
| `_send` / `get`/`post`/`put`/`delete` | Single authenticated HTTP path |
| `_publicPost` / `_publicGet` | Unauthenticated auth/system calls |
| `activateDevice` | Register device + start sensor + session; honors `isKnownDevice` skip warm-up |
| `permanentlyUnpairSensor` | Backend permanent unpair |
| `uploadGlucose` / `saveMeasurement` | Sync live/offline samples |
| Token helpers | `restoreSession`, `_saveTokens`, `_clearTokens`, `_refresh` |

## Guards & background

| Symbol | File | Responsibility |
|--------|------|----------------|
| `BluetoothConnectionGuard` | `services/bluetooth/connection_guard.dart` (+ shim) | BT off dialog/notif; restore → reconnect; **no unbind** |
| `SensorUnpairGuard` | `services/sensor/unpair_guard.dart` (+ shim) | Gate permanent unpair; activation disclaimer |
| `GlucoseUploadQueueStore` | `services/glucose/upload_queue_store.dart` (+ shim) | Offline bulk queue |
| `CgmSdk.ensureCollectionRunning` | `packages/cgm_sdk` | FGS + BLE collection |
| `handleWellnessNotificationAction` | `services/notifications/wellness_notification_actions.dart` (+ shim) | Log water from notification |
| `handleBluetoothNotificationAction` | BT guard | Enable-BT notification tap |

## Safety invariants

- Never call permanent unpair / `unbind` from lifecycle, logout, or auto-reconnect.
- Soft disconnect / link-loss uses pause + nudge reconnect — not bond removal.
- Single BLE stack: `CgmSdk` only; no duplicate connection managers per controller.
