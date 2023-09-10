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

