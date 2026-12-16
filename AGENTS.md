# Viper — agent notes

- SwiftPM package: `ViperCore` (library), `Viper` (SwiftUI app executable), `ViperCoreTests`, `ViperAppTests` (tests against `@testable import Viper`).
- Build: `swift build`. Tests: `swift test` (CI runs `swift test` and `swift build -c release`).
- App bundle: `bash scripts/build-app.sh release` → `dist/Viper.app` (ad-hoc signed; `--distribution` needs `VIPER_SIGN_IDENTITY` and `VIPER_NOTARY_PROFILE`).
- Benchmarks (opt-in): `VIPER_RUN_PERFORMANCE_BENCHMARKS=1 swift test -c release --filter "ScanPerformanceTests|BackendPerformanceTests"`.
- Whole-app baselines: `bash scripts/measure-app.sh` (quit any running Viper first; don't run builds at the same time).
- App-model tests must isolate state through `AppEnvironment.current` (temp dirs, a defaults suite, fake closures, `systemIntegration = false`) and must never call real package managers.
- Busy state lives in `OperationCoordinator` (`AppModel.operations`). Guard with `operations.blocker(for:)` and pair `startOperation`/`endOperation` on every exit path.
- Docs: `docs/ARCHITECTURE.md`, `docs/PERFORMANCE.md`, `docs/TESTING.md`, `docs/IMPROVEMENTS.md` (backlog).
