# GeoDrop native field app

Real Flutter **3.50.1** / Dart **3.14.0**, native SQLite, GPS, camera/JPEG compression, secure credentials, constrained Android WorkManager retries. This is not an Expo or browser substitute.

## Install a reproducible SDK

From the repository root:

```sh
bash scripts/install-flutter.sh
export PATH="$PWD/.cache/flutter-sdk/bin:$PATH"
export PUB_CACHE="$HOME/.cache/dart-pub"
cd mobile
flutter pub get
flutter analyze
flutter test --reporter expanded
```

The SDK installer pins revision `ae9b586f34`; the complete resolved native dependency graph is in pubspec.lock. Packages and SDK caches are deliberately not committed. Updating plugins requires renewed analysis, tests and platform build/device verification. The npm audit report covers the server/web packages only, not the Dart ecosystem.

## Run on Android / iOS

Install the Android SDK, accept licenses and configure an emulator/device before `flutter run`. iOS requires Xcode/macOS, signing and a supported device/simulator. Neither platform toolchain is installed/verified in this sandbox. No signed APK, AAB, IPA or physical-device test is claimed.

Start the standalone Nest service with a persistent PostgreSQL/PostGIS database. On the phone enter its **reachable HTTPS origin only**, without `/apps/geodrop`. Never enter the sandbox's localhost from a remote device. Android debug builds allow local HTTP for development (emulator host `10.0.2.2` if appropriate); release UI rejects HTTP. On iOS, use HTTPS rather than relaxing App Transport Security.

Demo inspector IDs: `amara`, `eric`; default password `demo-progress2023` unless changed before seeding. Authenticate online once. Credentials are stored with flutter_secure_storage. Tokens expire after one hour; the app does not implement a refresh-token service. Reauthenticate the same server/account to resume, and do not change server/account just to clear an authentication error.

1. Enter a title, take a photograph and obtain a fresh GPS fix.
2. **Save safely offline** commits the entire capture transaction to SQLite before scheduling a worker.
3. Pending captures stay visible with attempts/errors. **Sync now** or explicit retry sends only server-missing chunks.
4. Completion is acknowledged locally only after full server verification and an atomic inspection commit. Lost ACKs can replay safely.

Android backup is disabled in the manifest. The SQLite database itself is not encrypted; secure token storage does not encrypt inspection images. Review device security and retention before sensitive use.

## Background execution boundaries

Android initializes WorkManager with a unique 15-minute periodic job plus network-constrained one-off work after saves/sign-in. OS battery policy, force-stop and vendor restrictions can delay or suppress execution. It is best-effort and must be tested on target hardware. Foreground resume also attempts sync.

**iOS foreground/resume sync only** is implemented here. Camera and when-in-use location descriptions are present; iOS background entitlements and BGTaskScheduler integration are not implemented. Do not claim iOS background parity.

## Actual executed tests

```sh
flutter analyze
flutter test --reporter expanded
# 10 unit/native SQLite/compression/origin/widget cases; real-HTTP case skipped without an origin
GEODROP_TEST_ORIGIN=http://127.0.0.1:4021 flutter test test/server_integration_test.dart --reporter expanded
```

Use a disposable **PostGIS-backed** Nest service for the real-HTTP case: it writes a test inspection. The integration test deliberately loses a response after the server accepts a chunk and after it commits completion, closes/reopens the SQLite file twice, then verifies one inspection, an image SHA-256 roundtrip and an actual PostGIS radius result.

The SQLite suite uses sqflite_common_ffi + the system SQLite engine, not an in-memory map. Offline exceptions, persisted exponential backoff, lease expiry, concurrent workers, origin/account isolation, partial chunk ACK loss and duplicate completion retry are covered. These are deterministic fault-injection tests, not proof of a physical radio/airplane-mode toggle or platform secure-keystore roundtrip.

## Local schema and retention

`captures` stores immutable manifest JSON and image BLOB together with account/origin, lease token/expiry, server identifiers, chunk checkpoint, attempts, next-at and error state. SYNCED rows stay as local receipts; there is deliberately no automatic deletion before a successful server receipt. A reviewed encrypted-at-rest / retention / logout-wipe policy is future production work.
