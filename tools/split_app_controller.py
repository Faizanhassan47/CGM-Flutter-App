# Split app_controller.dart into domain mixins using brace-balanced extraction.
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
PATH = ROOT / "lib/state/app_controller.dart"
BAK = ROOT / "lib/state/app_controller.dart.bak"

ORCHESTRATION = {"initialize", "_bootstrapHeavy", "_hydrateSecondary"}
BASE_KEEP = {"dispose", "_bumpSession", "_bumpTelemetry", "_bumpBusy", "__ctor__"}

CROSS_MIXIN_API = """
  // Cross-mixin API — implementations live in domain mixins (same library).
  Future<void> _restoreWarmupDeadline({bool scheduleNotification = true});
  Future<bool> hydrateMeFromLocal();
  Future<void> loadActiveDeviceAndSensor();
  Future<void> _clearStaleWarmupPrefsIfPastAge();
  Future<void> _clearDeviceSetupSkipped();
  Future<void> _restoreDeviceSetupSkipped();
  Future<void> _attachSdkStreams();
  Future<void> restoreLastReadingForHome();
  Future<void> ensureBleBackgroundCollection();
  Future<void> _startBluetoothConnectionGuard();
  Future<void> _clearWarmupPrefs(SharedPreferences prefs, {bool cancelNotification = true});
  Future<void> refreshHistory();
  Future<void> flushPendingUploads();
  Future<void> loadFamily();
  Future<void> loadAlerts({String? severity, String? alertType, int page = 1, int pageSize = 25, bool append = false});
  Future<void> loadReports({String? startDate, String? endDate});
  Future<void> loadOvernightReport();
  Future<void> sendPhoneHardwareLogs();
  Future<void> _connectRealtimeHub();
  void _startFamilyAlertPolling();
  void _stopFamilyAlertPolling();
  Future<void> _restoreWellnessReminders();
  Future<void> _flushWellnessOfflineQueue();
  Future<void> _syncDeviceStateAfterAuth({required bool forceSetup});
  Future<void> checkWarmupFinished();
  Future<T> withBusy<T>(Future<T> Function() action);
  Future<void> _run(Future<void> Function() action);
  void _clearHomeDisplayed();
  Future<void> _clearUploadQueue();
  Future<void> refreshMe();
"""

MIXIN_ON = {
    "auth_session_controller.dart": "AppControllerBase",
    "glucose_sync_controller.dart": "AppControllerBase",
    "sensor_session_controller.dart": "AppControllerBase, GlucoseSyncControllerMixin",
    "wellness_controller.dart": "AppControllerBase, AuthSessionControllerMixin",
    "family_alerts_controller.dart": "AppControllerBase, AuthSessionControllerMixin",
}

FACADE_MIXINS = """
        AuthSessionControllerMixin,
        GlucoseSyncControllerMixin,
        SensorSessionControllerMixin,
        WellnessControllerMixin,
        FamilyAlertsControllerMixin"""

AUTH = {
    "_persistProfileCompleted", "_isExternalGooglePhoto", "_looksLikeUploadedAvatar",
    "resolveProfilePictureUrl", "ensureProfilePictureResolved", "hydrateMeFromLocal",
    "refreshMe", "loadUserProfile", "_forceLogoutInactive", "_applyMeData", "_seedMeFromAuthUser",
    "saveProfile", "uploadProfilePicture", "saveLanguage", "setPreferences", "_syncNotificationPrefs",
    "login", "_completeAuthenticatedSession", "verifyEmailCode", "resendEmailVerificationCode",
    "beginEmailVerification", "cancelEmailVerification", "_googlePhotoPrefsKey", "_cacheGooglePhoto",
    "_restoreGooglePhotoIfNeeded", "ensureGoogleProfilePhoto", "googleLogin", "register",
    "forgotPassword", "verifyResetCode", "resetPassword", "changePassword", "deleteAccount",
    "logout", "clearError", "_run", "withBusy",
}
SENSOR = {
    "skipDeviceSetup", "_restoreDeviceSetupSkipped", "_clearDeviceSetupSkipped",
    "_clearLocalDeviceState", "_syncDeviceStateAfterAuth", "_clearWarmupPrefs", "_persistWarmupDeadline",
    "_notifySensorReadyIfNeeded", "_clearStaleWarmupPrefsIfPastAge", "_restoreWarmupDeadline",
    "_promoteKnownBleSession", "_syncSensorSession", "loadActiveDeviceAndSensor", "onAppResumed",
    "checkWarmupFinished", "ensureBleBackgroundCollection", "_maybeRequestBatteryOptimizationExemption",
    "_startBluetoothConnectionGuard", "_onBluetoothRestoredByGuard", "requestPermissions", "scan",
    "bindQr", "disconnectSensor", "reconnectSensor", "unbind", "permanentlyUnpairSensor",
    "setDeviceType", "sendPhoneHardwareLogs",
}
GLUCOSE = {
    "_clearHomeDisplayed", "_maybeUpdateHomeDisplay", "_ensureHomeDisplayTimer",
    "restoreLastReadingForHome", "_readUploadQueue", "_writeUploadQueue", "_clearUploadQueue",
    "_scheduleBulkUpload", "_scheduleFailedRetry", "flushPendingUploads", "_networkReachable",
    "refreshHistory", "refreshLiveGlucose", "sampleFromServerRow", "fetchGlucoseHistoryPage",
    "fetchGlucoseSummary", "_notifyUiThrottled", "_trimHistory", "_appendHistory", "_isFreshLiveSample",
    "hydrateRecentGlucoseFromServer", "_setLatestIfNewer", "lastReadingDisplayAt", "_applySdkConnection",
    "_maybeNotifySensorDisconnect", "_attachSdkStreams", "_maybeLocalGlucoseAlert", "_ensureBinding",
    "displayMgDl", "_upload", "_exactMeasurementTimeUtc", "_enqueueUploadRows", "_flushUploadQueue",
}
FAMILY = {
    "_connectRealtimeHub", "_startFamilyAlertPolling", "_stopFamilyAlertPolling", "loadFamily",
    "createFamily", "joinFamily", "leaveFamily", "updateFamilyThresholds", "setFamilyMemberAlerts",
    "removeFamilyMember", "getFamilyMemberReport", "deleteFamily", "loadReports", "loadAlerts",
    "sendTestLocalNotification", "clearAlertHistory", "markAlertAsRead",
}
WELLNESS = {
    "_restoreWellnessReminders", "_flushWellnessOfflineQueue", "loadOvernightReport",
    "saveSleepSettings", "saveGlucoseTargetRange",
}

BUCKET: dict[str, str] = {}
for n, b in [
    *((n, "auth") for n in AUTH),
    *((n, "sensor") for n in SENSOR),
    *((n, "glucose") for n in GLUCOSE),
    *((n, "family") for n in FAMILY),
    *((n, "wellness") for n in WELLNESS),
]:
    BUCKET[n] = b


def method_name_at(lines: list[str], i: int) -> str | None:
    j = i
    while j < len(lines) and "@override" in lines[j]:
        j += 1
    if j >= len(lines):
        return None
    s = lines[j].strip()
    if s.startswith("AppController("):
        return "__ctor__"
    patterns = [
        (r"^Future<T>\s+(\w+)",),
        (r"^Future<.*>\s+(\w+)",),
        (r"^Future<void>\s+(\w+)",),
        (r"^void\s+(\w+)",),
        (r"^bool\s+get\s+(\w+)",),
        (r"^bool\s+(_\w+)",),
        (r"^String\s+get\s+(\w+)",),
        (r"^DateTime\??\s+get\s+(\w+)",),
        (r"^GlucoseSample\??\s+get\s+(\w+)",),
        (r"^static\s+GlucoseSample\??\s+(\w+)",),
        (r"^static\s+double\??\s+(\w+)",),
        (r"^static\s+String\s+(\w+)",),
        (r"^Future<bool>\s+(\w+)",),
        (r"^Future<List<.*>>\s+(\w+)",),
        (r"^Map<.*>\s+(\w+)",),
    ]
    for (p,) in patterns:
        m = re.match(p, s)
        if m:
            return m.group(1)
    # one-line bump methods
    m = re.match(r"^void\s+(_bump\w+)", s)
    if m:
        return m.group(1)
    return None


def extract_range(lines: list[str], i: int) -> tuple[int, int]:
    """Return [i, end) for member starting at line i."""
    if "=>" in lines[i] and "{" not in lines[i]:
        j = i
        while j < len(lines) and ";" not in lines[j]:
            j += 1
        return i, min(j + 1, len(lines))
    if "{" not in lines[i]:
        # might be multi-line signature
        j = i
        while j < len(lines) and "{" not in lines[j]:
            j += 1
        if j >= len(lines):
            return i, i + 1
        start = i
        brace = 0
        started = False
        while j < len(lines):
            for ch in lines[j]:
                if ch == "{":
                    brace += 1
                    started = True
                elif ch == "}":
                    brace -= 1
            if started and brace == 0:
                return start, j + 1
            j += 1
        return start, j
    brace = 0
    started = False
    j = i
    while j < len(lines):
        for ch in lines[j]:
            if ch == "{":
                brace += 1
                started = True
            elif ch == "}":
                brace -= 1
        if started and brace == 0:
            return i, j + 1
        j += 1
    return i, j


def is_skip_line(lines: list[str], i: int) -> bool:
    s = lines[i].strip()
    if not s or s.startswith("//"):
        return True
    if s.startswith("static const ") and "{" not in s:
        return True
    if re.match(
        r"^(bool|int|String|List|Map|Duration|Timer|GlucoseSample|DeviceStatus|WearInfo|"
        r"BackendBinding|ValueNotifier|StreamSubscription|Set|Completer|Future<void>\?|"
        r"double|CgmConnectionState|final)\b",
        s,
    ):
        if "{" not in s and "=>" not in s:
            return True
    if s.startswith("static const sensorLifeDays"):
        return True
    if re.match(r"^Map<[^>]+>\s+\w+\s*=", s):
        return True
    if re.match(r"^(bool|int)\s+\w+\s*=", s):
        return True
    return False


def signature_to_abstract(body: str) -> str | None:
    """Method/getter signature from full member text, as abstract declaration."""
    if body.strip().startswith("@override"):
        body = "\n".join(body.splitlines()[1:])
    lines = body.splitlines()
    sig: list[str] = []
    paren_depth = 0
    for line in lines:
        stripped = line.strip()
        for ch in line:
            if ch == "(":
                paren_depth += 1
            elif ch == ")":
                paren_depth -= 1
        if "=>" in line and paren_depth <= 0 and "{" not in line.split("=>")[0]:
            sig.append(line.split("=>", 1)[0].rstrip())
            break
        if "{" in line and paren_depth <= 0:
            sig.append(line.split("{", 1)[0].rstrip())
            break
        sig.append(line.rstrip("\n"))
    text = "\n".join(sig).strip()
    if not text or text.startswith("@"):
        return None
    text = re.sub(r"^static\s+", "", text)
    if text.endswith(";"):
        return f"  {text}\n"
    return f"  {text};\n"


def find_all_methods(lines: list[str], class_start: int, class_end: int):
    out = []
    i = class_start + 1
    while i < class_end:
        if not lines[i].startswith("  "):
            i += 1
            continue
        if is_skip_line(lines, i):
            i += 1
            continue
        name = method_name_at(lines, i)
        if not name or not re.match(r"^[_a-zA-Z][_a-zA-Z0-9]*$", name):
            i += 1
            continue
        start, end = extract_range(lines, i)
        out.append((name, start, end))
        i = end
    return out


def main():
    src = BAK.read_text(encoding="utf-8")
    lines = src.splitlines(keepends=True)
    class_start = next(i for i, l in enumerate(lines) if l.startswith("class AppController"))
    depth = 0
    class_end = class_start
    for i in range(class_start, len(lines)):
        for ch in lines[i]:
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
        if depth == 0 and i > class_start:
            class_end = i
            break

    methods = find_all_methods(lines, class_start, class_end)
    buckets = {k: [] for k in ["auth", "sensor", "glucose", "family", "wellness"]}
    remove: list[tuple[int, int]] = []
    facade_methods: list[str] = []
    unassigned = []

    for name, start, end in methods:
        body_text = "".join(lines[start:end])
        if name in BASE_KEEP:
            continue
        if name in ORCHESTRATION:
            facade_methods.append(body_text)
            remove.append((start, end))
            continue
        bucket = BUCKET.get(name)
        if not bucket:
            unassigned.append(name)
            continue
        buckets[bucket].append(body_text)
        remove.append((start, end))

    header = "".join(lines[:class_start])
    if "part 'auth_session_controller.dart'" not in header:
        header = header.replace(
            "import '../services/wellness_reminder_log.dart';\n",
            "import '../services/wellness_reminder_log.dart';\n\n"
            "part 'auth_session_controller.dart';\n"
            "part 'sensor_session_controller.dart';\n"
            "part 'glucose_sync_controller.dart';\n"
            "part 'family_alerts_controller.dart';\n"
            "part 'wellness_controller.dart';\n",
        )

    body = lines[class_start : class_end + 1]
    body[0] = "abstract class AppControllerBase extends ChangeNotifier {\n"
    for idx, l in enumerate(body):
        if "AppController(this.api)" in l:
            body[idx] = l.replace("AppController(this.api)", "AppControllerBase(this.api)")
            break

    for start, end in sorted(remove, reverse=True):
        rs = start - class_start
        re_ = end - class_start
        del body[rs:re_]

    for idx, l in enumerate(body):
        if "void dispose()" in l:
            body.insert(idx, CROSS_MIXIN_API)
            break

    facade = f"""
/// Facade composing domain mixins (same public API as before split).
class AppController extends AppControllerBase
    with{FACADE_MIXINS} {{
  AppController(super.api);
{"".join(facade_methods)}}}
"""
    if body[-1].strip() == "}":
        # Close base class, then facade
        base_text = header + "".join(body[:-1]) + "}\n" + facade
    else:
        base_text = header + "".join(body) + "\n" + facade

    PATH.write_text(base_text, encoding="utf-8")

    parts = {
        "auth_session_controller.dart": "AuthSessionControllerMixin",
        "sensor_session_controller.dart": "SensorSessionControllerMixin",
        "glucose_sync_controller.dart": "GlucoseSyncControllerMixin",
        "family_alerts_controller.dart": "FamilyAlertsControllerMixin",
        "wellness_controller.dart": "WellnessControllerMixin",
    }
    bucket_by_file = {
        "auth_session_controller.dart": "auth",
        "sensor_session_controller.dart": "sensor",
        "glucose_sync_controller.dart": "glucose",
        "family_alerts_controller.dart": "family",
        "wellness_controller.dart": "wellness",
    }
    for fname, mixin in parts.items():
        bk = bucket_by_file[fname]
        on_type = MIXIN_ON[fname]
        content = f"part of 'app_controller.dart';\n\nmixin {mixin} on {on_type} {{\n"
        for b in buckets[bk]:
            content += b
        content += "}\n"
        (ROOT / "lib/state" / fname).write_text(content, encoding="utf-8")

    print({k: len(buckets[k]) for k in buckets})
    print("unassigned:", unassigned)


if __name__ == "__main__":
    main()