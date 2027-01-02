# KME POS Mobile

Android (Flutter/Dart) port of the desktop `kme_pos_2026_FINAL_v7_68.py` POS app.

## How this repo builds

`kme_src/` holds exactly the delivered `pubspec.yaml`, `assets/`, and `lib/` — no `android/`
scaffolding is committed here on purpose, because `flutter create` generates it fresh.

The GitHub Actions workflow in `.github/workflows/build.yml` does, on every push to `main`
(or manually via the Actions tab → "Run workflow"):

1. Sets up Flutter (stable channel) and Java 17 on a GitHub-hosted Ubuntu runner.
2. Runs `flutter create --platforms=android --org com.kmesoftware kme_pos_mobile` to generate
   the Android project scaffold.
3. Copies `kme_src/pubspec.yaml`, `kme_src/assets/`, `kme_src/lib/` into that scaffold.
4. `flutter pub get`, then `flutter analyze` (the first real Dart type-check this code has ever
   had — the cloud environment it was written in has no network access to download the Dart
   SDK, so everything up to this point was verified by static checks and real-SQLite Python
   mirrors of the business logic only, never an actual compile).
5. `flutter build apk --release --dart-define=KME8_LICENSE_SECRET=...` using a **repo secret**
   named `KME8_LICENSE_SECRET` (set it under **Settings → Secrets and variables → Actions →
   New repository secret** — must be the exact same value your desktop build's
   `kme_build_prep.py` wrote into `kme_build_secret.key`).
6. Uploads the signed-debug-key release APK as a workflow artifact, downloadable from the
   Actions run's summary page for 30 days.

## Getting the APK

Go to the **Actions** tab → the latest "Build KME POS Mobile APK" run → scroll to
**Artifacts** → download `kme-pos-mobile-release-apk.zip` → unzip → `app-release.apk`.

See `kme_src/PHASE_A_TO_D2_README.md` for the full build/feature/scope documentation.
