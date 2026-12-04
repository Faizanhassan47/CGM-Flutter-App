# Forwards phone localhost:5000 -> PC :5000 (backup if CGM_DEV_HOST is on a different network)
adb reverse tcp:5000 tcp:5000
adb reverse --list
