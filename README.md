# Aima / Circle CGM Flutter app

Patient UI + vendor CGM SDK (`packages/cgm_sdk`) + Node backend.

## Documentation

- [Developer handover](docs/HANDOVER.md)
- [File structure](docs/FILE_STRUCTURE.md)
- [API map](docs/API_MAP.md)
- [Function map](docs/FUNCTION_MAP.md)
- [CGM flow](docs/CGM_FLOW.md)
- [Performance notes](docs/PERFORMANCE.md)
- [Deliverables / regression status](docs/DELIVERABLES.md)

## Run backend

Use the Node app under `New app with node backend/New_node` (or your current Nest/Node process). Example:

```powershell
cd "D:\Code\CGM\New app with node backend\New_node"
npm install
npm run start:dev
```

## Run Flutter (USB Android)

```powershell
cd "D:\Code\CGM\New app with node backend\Floter new app"
adb reverse tcp:5000 tcp:5000
flutter pub get
flutter run --dart-define=CGM_API_BASE_URL=http://127.0.0.1:5000/
```

Emulator (typical host loopback mapping):

```powershell
flutter run --dart-define=CGM_API_BASE_URL=http://10.0.2.2:5000/
```

LAN phone: set `CGM_API_BASE_URL` to your PC LAN IP (same Wi‑Fi), e.g. `http://192.168.x.x:5000/`.

## Build APK

```powershell
cd "D:\Code\CGM\New app with node backend\Floter new app"
flutter build apk --debug
```

Output: `build/app/outputs/flutter-apk/app-debug.apk`

BLE activation needs a real phone, Bluetooth, camera permission, and a valid sensor QR. Emulators alone are not enough for CGM validation.
