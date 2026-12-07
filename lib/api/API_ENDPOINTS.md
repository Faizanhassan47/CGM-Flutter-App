# Circle CGM — Flutter API catalog

Source: `lib/api/endpoints.dart`  
Backend: `cgm-node` (`/api/...` routes)

Paths below are relative to the API base URL. Auth = Bearer JWT unless noted.

---

## 1. Health

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 1 | `GET` | `health` | Service OK |
| 2 | `GET` | `health/live` | Liveness probe |
| 3 | `GET` | `health/ready` | Readiness + DB ping |

---

## 2. Auth (`api/Auth`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 4 | `POST` | `api/Auth/login` | Email + password sign-in. Stores `LastLoginDeviceInfo` / `LastLoginDeviceId` from body. Returns access + refresh tokens. |
| 5 | `POST` | `api/Auth/register` | Start signup — queues pending user and sends email OTP (user row created after verify). |
| 6 | `POST` | `api/Auth/social` | Google Sign-In with `idToken`. Creates/links user; updates last-login device fields. |
| 7 | `POST` | `api/Auth/refresh-token` | Silent JWT refresh (app auto-calls on 401). |
| 8 | `POST` | `api/Auth/verify-email` | Confirm email OTP; creates `Users` + profile; issues tokens. |
| 9 | `POST` | `api/Auth/resend-verification` | Resend signup email OTP. |
| 10 | `POST` | `api/Auth/forgot-password` | Send password-reset code to email. |
| 11 | `POST` | `api/Auth/verify-reset-code` | Validate password-reset code. |
| 12 | `POST` | `api/Auth/reset-password` | Set new password after reset code. |
| 13 | `POST` | `api/Auth/change-password` | Change password while logged in. |
| 14 | `POST` | `api/Auth/logout` | Sign out / invalidate current session. |
| 15 | `POST` | `api/Auth/logout-all` | Invalidate all sessions for the user. |
| 16 | `DELETE` | `api/Auth/account` | Soft-delete account. |

---

## 3. Profile (`api/Profile`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 17 | `GET` | `api/Profile` | Load patient profile (targets, prefs, demographics). |
| 18 | `PUT` | `api/Profile` | Update profile / prefs / glucose targets. |
| 19 | `GET` | `api/Profile/picture` | Get avatar URL. |
| 20 | `POST` | `api/Profile/picture` | Upload avatar image. |

---

## 4. Diet assistant

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 21 | `POST` | `api/DietAssistant/chat` | Diet Q&A chat. *(May be missing / legacy on current node — `worksOnNewNode: false`.)* |

---

## 5. Devices (`api/Devices`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 22 | `GET` | `api/Devices` | List active CGM devices for the user. |
| 23 | `POST` | `api/Devices/register` | Register / update transmitter (serial, BLE name, model). Also upserts **`DeviceConnectedPhones`** when `mobileDeviceId` / `mobileDeviceInfo` are sent (phone that connected the sensor). |
| 24 | `GET` | `api/Devices/:id` | Device details (includes `createdAt`). |
| 25 | `PUT` | `api/Devices/:id/status` | Update connection / battery / firmware status. |
| 26 | `DELETE` | `api/Devices/:id` | Soft-remove device (mark inactive / disconnected). |

---

## 6. Sensors (`api/Sensors` + `api/sensor`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 27 | `GET` | `api/Sensors/active` | Active sensor + session for current user. |
| 28 | `POST` | `api/Sensors/start` | Start sensor wear; links `deviceId` + `sensorIdentifier` (warmup / active). |
| 29 | `POST` | `api/Sensors/stop` | Stop / end sensor session. |
| 30 | `POST` | `api/Sensors/calibrate` | Calibration stub / reference BG. |
| 31 | `POST` | `api/sensor/activate` | Create or reuse `sensor_sessions` warm-up row. |
| 32 | `GET` | `api/sensor/session` | Current warm-up session state. |
| 33 | `POST` | `api/sensor/ready` | Mark session active after BLE ready. |

**Typical connect flow:** `POST Devices/register` → `POST Sensors/start` → (optional) `POST sensor/activate` / `sensor/ready`.

---

## 7. Glucose (`api/Glucose`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 34 | `POST` | `api/Glucose/measurement` | Upload one glucose reading. |
| 35 | `POST` | `api/Glucose/sync-bulk` | Bulk upload readings (up to 500). |
| 36 | `GET` | `api/Glucose/history` | Paginated history (`pageSize` max 100). |
| 37 | `GET` | `api/Glucose/summary` | Range aggregates / time-in-range. |
| 38 | `GET` | `api/Glucose/latest` | Latest reading for the user. |

---

## 8. Alerts (`api/Alerts` + `api/alert-rules`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 39 | `GET` | `api/Alerts` | Alert inbox for the user. |
| 40 | `PUT` | `api/Alerts/:id/read` | Mark one alert as read. |
| 41 | `DELETE` | `api/Alerts/history` | Clear alert history. |
| 42 | `GET` | `api/alert-rules` | List glucose alert rules. |
| 43 | `POST` | `api/alert-rules` | Create alert rule. |
| 44 | `PUT` | `api/alert-rules/:id` | Update alert rule. |
| 45 | `DELETE` | `api/alert-rules/:id` | Delete alert rule. |

---

## 9. Reports (`api/Reports`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 46 | `GET` | `api/Reports/detailed` | Detailed clinical report. *(Legacy / may 404 on current node.)* |
| 47 | `GET` | `api/Reports/agp` | AGP report. *(Legacy / may 404.)* |
| 48 | `GET` | `api/Reports/overnight` | Overnight report. *(Legacy / may 404.)* |

---

## 10. Family (`api/Family`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 49 | `GET` | `api/Family` | Current family circle. |
| 50 | `GET` | `api/Family/members` | Family members list. |
| 51 | `POST` | `api/Family/create` | Create family circle. |
| 52 | `POST` | `api/Family/join` | Join by referral code. |
| 53 | `POST` | `api/Family/leave` | Leave family. |
| 54 | `DELETE` | `api/Family` | Delete family (owner). |
| 55 | `PUT` | `api/Family/thresholds` | Shared glucose thresholds for the circle. |
| 56 | `GET` | `api/Family/weekly-report` | Family weekly report. |
| 57 | `POST` | `api/Family/notify` | Manual family notify. |
| 58 | `DELETE` | `api/Family/members/:memberId` | Remove member. |
| 59 | `PUT` | `api/Family/members/:memberId/role` | Change member role. |
| 60 | `PUT` | `api/Family/members/:userId/alerts` | Member alert preferences. |
| 61 | `GET` | `api/Family/members/:userId/report-summary` | Member report summary. |

---

## 11. Wellness (`api/wellness`)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 62 | `GET` | `api/wellness/reminders` | Reminder settings. |
| 63 | `PUT` | `api/wellness/reminders` | Save reminder settings. |
| 64 | `POST` | `api/wellness/reminder-schedules` | Add meal reminder schedule. |
| 65 | `PATCH` | `api/wellness/reminder-schedules/:id` | Update meal schedule. |
| 66 | `DELETE` | `api/wellness/reminder-schedules/:id` | Delete meal schedule. |
| 67 | `GET` | `api/wellness/today` | Today meal / water summary. |
| 68 | `GET` | `api/wellness/meals` | List meals. |
| 69 | `POST` | `api/wellness/meals` | Log a meal. |
| 70 | `PATCH` | `api/wellness/meals/:id` | Update meal. |
| 71 | `DELETE` | `api/wellness/meals/:id` | Delete meal. |
| 72 | `GET` | `api/wellness/meal-glucose/:id` | Glucose around a meal. |
| 73 | `GET` | `api/wellness/water` | List water logs. |
| 74 | `POST` | `api/wellness/water` | Log water. |
| 75 | `DELETE` | `api/wellness/water/:id` | Delete water log. |
| 76 | `GET` | `api/wellness/activities` | List activities. |
| 77 | `POST` | `api/wellness/activities` | Log activity. |
| 78 | `DELETE` | `api/wellness/activities/:id` | Delete activity. |

---

## 12. Notifications / realtime

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 79 | `GET` | `api/notification-endpoints/status` | FCM status (public). |
| 80 | `GET` | `api/notification-endpoints` | List registered push endpoints. |
| 81 | `POST` | `api/notification-endpoints` | Register FCM push token. |
| 82 | `DELETE` | `api/notification-endpoints/:id` | Remove push endpoint. |
| 83 | `WS` | `hubs/glucose` | Socket.IO live glucose / notifications hub. |

---

## 13. Legacy (may 404 on current node)

| # | Method | Path | What it does |
|---|--------|------|----------------|
| 84 | `GET` | `api/AppVersion/latest` | App version check. |
| 85 | `GET` | `api/Articles` | Articles list. |
| 86 | `GET` | `api/Dictionaries/foods` | Foods dictionary. |
| 87 | `GET` | `api/Dictionaries/insulins` | Insulins dictionary. |
| 88 | `GET` | `api/Dictionaries/moods` | Moods dictionary. |
| 89 | `POST` | `api/DeviceHardware/log` | Phone hardware log. |

---

## Admin APIs (dashboard only — not in Flutter `Endpoints`)

Used by **CGM-Dashboard**, not the mobile app:

| Method | Path | What it does |
|--------|------|----------------|
| `GET` | `api/Admin/stats` | Platform KPIs |
| `GET` | `api/Admin/users` | Paginated users (includes `lastLoginDeviceInfo`) |
| `GET` | `api/Admin/users/:id` | User detail + devices + sensors + connected phones |
| `POST` | `api/Admin/users` | Create user / admin |
| `POST` | `api/Admin/users/:id/reset-password` | Reset password |
| `PATCH` | `api/Admin/users/:id/role` | Change role |
| `GET` | `api/Admin/sensors` | Sensors list |
| `GET` | `api/Admin/devices` | Devices list |
| `GET` | `api/Admin/glucose` | Glucose readings (`userId`, `sensorId`, date range, pagination) |
| `GET` | `api/Admin/logs` | Activity logs |
| `GET` | `api/Admin/family-data` | Family circles overview |

---

## Phone / device tracking (reminder)

| Concern | When | Storage |
|---------|------|---------|
| **Last login device** | Auth login / social / verify-email | `Users.LastLoginDeviceInfo`, `LastLoginDeviceId` |
| **Sensor connected mobile** | `POST api/Devices/register` | `DeviceConnectedPhones` (linked by `DeviceId` → Sensors) |
