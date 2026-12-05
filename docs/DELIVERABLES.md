# Reorg deliverables package

Completed staged Flutter frontend reorganization (Phases 0–7). UI contracts, API contracts, and CGM safety behavior were not intentionally changed.

## 1. Final folder structure

See [FILE_STRUCTURE.md](FILE_STRUCTURE.md). Highlights:

```
lib/
  api/pages/           endpoint maps + *_api.dart mixins (part of ApiService)
  features/{auth,home,history,alerts,profile,reports,wellness,onboarding,shell}/
  core/                shared widgets, theme, constants, utils (incl. app_log, ui_perf)
  services/{bluetooth,sensor,glucose,notifications,sync,reports,system}/ + shims
  state/               AppController facade + domain mixins
packages/cgm_sdk/      unchanged protocol package
docs/                  handover set
```

## 2. Old → new file mapping

| Old | New |
|-----|-----|
| `lib/screens/**` | `lib/features/<module>/presentation/**` |
| `home_screen` private widgets | `features/home/presentation/widgets/*` |
| `ApiService` domain methods | `api/pages/*_api.dart` (mixins) |
| `AppController` domain methods | `state/*_controller.dart` (mixins) |
| Service flat files | Domain folders + **shim re-exports at old paths** |

Full screen map: Phase 4 table in git history / [FILE_STRUCTURE.md](FILE_STRUCTURE.md).

## 3. Modified areas (summary)

- Docs under `docs/` + README links
- `lib/services/api_service.dart` + 10 page API parts
- `lib/state/app_controller.dart` + 5 domain mixins
- Home widgets extraction
- All former `screens/` → `features/`
- Services domain grouping + barrels + shims
- Perf: history cap, image cache, list cache, `appLog`, logout timer cancel

## 4. Removed / redundant

| Item | Justification |
|------|----------------|
| `lib/screens/` tree | Migrated to `features/`; folder removed when empty |
| Duplicate service paths | Old filenames kept as one-line `export` shims (not deleted) so imports keep working |
| No intentional feature/UI removals | Per plan |

Backup artifact (optional cleanup): `lib/state/app_controller.dart.bak` from the split script — not used at runtime.

## 5. Page → API mapping

See [API_MAP.md](API_MAP.md).

## 6. Function responsibility mapping

See [FUNCTION_MAP.md](FUNCTION_MAP.md) and [CGM_FLOW.md](CGM_FLOW.md).

## 7. Performance improvements

See [PERFORMANCE.md](PERFORMANCE.md).

## 8. Before/after benchmarks

**Not measured** on physical 2 GB hardware. Do not claim RAM/jank wins without DevTools captures.

## 9. Regression test results

| Check | Result |
|-------|--------|
| `flutter analyze lib/` | **0 errors** (warnings/info remain, mostly missing `@override` on mixins + pre-existing unused helpers) |
| Automated widget/integration tests | **Not run** in this pass (project may lack comprehensive suite) |
| Physical device CGM (pair/warmup/FGS/unpair) | **Unverified** in this pass |
| Visual smoke of every screen | **Unverified** on device — compile/import path validated via analyze |

## 10. Developer handover

Start at [HANDOVER.md](HANDOVER.md).

## 11. Remaining issues / unverified

- Overnight BLE + OEM battery optimization
- Physical 2 GB RAM profiling
- Mixin `@override` info noise in `lib/state/`
- Abstract forward “unused_element” warnings on `AppControllerBase` (false positives from cross-mixin API)
- `app_controller.dart.bak` / `tools/split_app_controller.py` cleanup optional
- End-to-end login → Home → History → Linked device unpair on a real sensor
