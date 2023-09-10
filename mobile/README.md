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
