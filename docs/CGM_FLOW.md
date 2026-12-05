# CGM flow — pairing through unpair protection

```mermaid
flowchart TD
  scan[Scan_or_QR_bind]
  activate[activateDevice_API]
  known{isKnownDevice}
  warmup[Two_hour_warmup]
  ready[markSensorSessionReady]
  collect[BLE_collect_plus_upload]
  bg[FGS_background_on_lock]
  loss[Link_loss_soft_pause]
  nudge[nudgeNow_reconnect]
  btOff[BT_off_guard_dialog]
  unpairGate[SensorUnpairGuard]
  unpair[permanentlyUnpairSensor]
  expire[Fourteen_day_expiry]

  scan --> activate
  activate --> known
  known -->|yes| ready
  known -->|no| warmup
  warmup --> ready
  ready --> collect
  collect --> bg
  collect --> loss
  loss --> nudge
  nudge --> collect
  collect --> btOff
  btOff -->|restored| nudge
  collect --> expire
  expire --> unpairGate
  unpairGate -->|confirmed| unpair
```

## Pairing

1. Device setup / pairing guide requests permissions and scans (or QR).
2. `SensorUnpairGuard.showActivationDisclaimer` before first bind when required.
3. `AppController.bindQr` → SDK bind → `ApiService.activateDevice`.
4. Backend may return `isKnownDevice: true` → `skipWarmup` / zero warm-up minutes (no Home cooldown).
5. New BLE ids get warm-up row (`sensor_sessions`) and Home warm-up UI.

## Warm-up

- Duration from `AppConfig.sensorWarmupMinutes` (typically 120).
- Home suppresses live readings until warm-up complete and BLE ready (`markSensorSessionReady`).
- Known-BLE reconnect path skips warm-up timer.

## Measurement collection

- Live samples via `CgmSdk.glucose` → AppController → local history buffer (capped) → upload queue / `saveMeasurement` / `uploadGlucose`.
- Offline: `GlucoseUploadQueueStore`; flush on resume / connectivity.

## Background monitoring

- App pause/hidden → `ensureBleBackgroundCollection` (Android FGS via `cgm_sdk`).
- Screen lock must keep collection; do not tear down BLE subscriptions on background.
- Soft link-loss: pause collection briefly, exponential reconnect with `nudgeNow` — **not** full stop + long backoff only.

## Bluetooth Connection Guard

- Watches adapter; foreground dialog (`BluetoothInterruptedDialog`); background local notification.
- On restore: reconnect hook — never permanent unpair.

## Sensor Unpair Protection

- Gates: not activated, warming up, active protected, expired, temporary disconnect, BT off.
- Permanent removal only after multi-step confirmation → `permanentlyUnpairSensor`.
- Logout / temporary disconnect / cleanup **must not** call unbind/removeBond/forget.

## Expiry

- Fourteen-day sensor lifespan tracked via session / sensor life fields on AppController.
- Expired state unlocks permanent unpair flow; UI still must go through the guard.
