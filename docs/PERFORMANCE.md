# Performance notes (2 GB RAM target)

## Changes in this pass

| Area | Change |
|------|--------|
| UI history buffer | Cap lowered **800 → 600** samples (`AppControllerBase._maxUiHistory`); overflow stays on disk via upload queue |
| Image cache | Release: **16** images / **16 MB**; debug unchanged at 24 / 24 MB |
| List cache extent | Low-end: **48** px (was 80) |
| Chart points | Centralized `UiPerf.chartMaxPoints` (48 low-end / 96 else); Home chart uses it |
| Logging | `appLog` no-ops in release; BT guard + realtime hub switched to `appLog`; `LoggingHttpClient` already skipped in release |
| Logout cleanup | Cancels home display, connection-hold, and UI notify timers (plus existing upload/family timers) |
| Rebuild scope | Existing `sessionRevision` / `telemetryRevision` / `busyRevision` + Home `RepaintBoundary` around chart preserved |

## Not changed (safety)

- BLE sample cadence / FGS / nudge reconnect
- Warm-up and unpair protection
- Notification delivery paths

## Benchmarks

**Not measured on physical 2 GB hardware in this pass.** Before/after memory and jank numbers are **unverified**. Use Flutter DevTools Memory + Performance on a low-end device to validate.

## Remaining / unverified

- Overnight BLE + FGS on OEM battery savers
- Chart scroll jank with full 14-day server pages (History uses pagination; Home uses capped buffer)
- Avatar decode cost under flaky networks
