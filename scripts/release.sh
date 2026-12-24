#!/usr/bin/env bash
# Builds, signs and publishes a release from this computer, for when you do not want the signing key on
# GitHub. It produces exactly what .github/workflows/release.yml produces, so use one or the other for a
# given version, not both.
#
#   scripts/release.sh 2026.11.18
#
# Needs: Flutter 3.24.5 on PATH, Java 21, the Android SDK, the GitHub CLI (gh, logged in), and a file with
# the signing settings (default ~/.android/ltvl-fork.env) that defines KEYSTORE_FILE, KEYSTORE_PASSWORD,
# KEY_ALIAS and KEY_PASSWORD. Use the same keystore every time, or installed apps will refuse the update.
set -euo pipefail

VERSION="${1:?usage: scripts/release.sh <version>   (for example 2026.11.18)}"
VERSION="${VERSION#v}"
TAG="v$VERSION"
ENV_FILE="${KEYSTORE_ENV:-$HOME/.android/ltvl-fork.env}"

cd "$(dirname "$0")/.."
[ -f "$ENV_FILE" ] || { echo "Missing $ENV_FILE (see the comments at the top of this script)" >&2; exit 1; }
set -a; . "$ENV_FILE"; set +a

# Gradle builds an unsigned APK without complaint when it cannot find the keystore, and Android refuses to
# install that as an update. So stop here if anything is missing, and check the APKs again before publishing.
for name in KEYSTORE_FILE KEYSTORE_PASSWORD KEY_ALIAS KEY_PASSWORD; do
  [ -n "${!name:-}" ] || { echo "$ENV_FILE does not set $name." >&2; exit 1; }
done
# Gradle looks for a relative path in android/app, not here.
case "$KEYSTORE_FILE" in /*) ;; *) echo "KEYSTORE_FILE must be a full path, not $KEYSTORE_FILE" >&2; exit 1 ;; esac
[ -f "$KEYSTORE_FILE" ] || { echo "The keystore $KEYSTORE_FILE does not exist." >&2; exit 1; }
APKSIGNER="$(command -v apksigner || true)"
if [ -z "$APKSIGNER" ]; then
  SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
  APKSIGNER="$(ls -d "$SDK"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1 || true)"
fi
[ -x "$APKSIGNER" ] || { echo "apksigner not found. Install the Android build-tools or set ANDROID_HOME." >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || { echo "The working tree is not clean; commit or stash first." >&2; exit 1; }
git rev-parse "$TAG" >/dev/null 2>&1 && { echo "Tag $TAG already exists." >&2; exit 1; }

# The release is tagged on exactly the commit that is built, so GitHub must have it.
COMMIT="$(git rev-parse HEAD)"
git fetch --quiet origin
[ -n "$(git branch -r --contains "$COMMIT")" ] || { echo "Push the current commit first." >&2; exit 1; }

echo "== packages and generated files"
flutter pub get
flutter pub run build_runner build --delete-conflicting-outputs
flutter pub run drift_dev schema generate drift_schemas/ test/generated_migrations/

# The tests run next to the build to save time. Nothing is published unless both succeed.
TEST_LOG="$(mktemp)"
echo "== tests (in the background, log: $TEST_LOG)"
flutter test --no-pub --reporter expanded >"$TEST_LOG" 2>&1 &
TESTS=$!
trap 'kill "$TESTS" 2>/dev/null || true' EXIT

BUILD=$((10000 + $(git rev-list --count HEAD)))
echo "== building $VERSION ($BUILD)"
flutter build apk --no-pub --release --split-debug-info="build/symbols/$VERSION" --split-per-abi --target-platform android-arm,android-arm64 --build-name "$VERSION" --build-number "$BUILD"
flutter build apk --no-pub --release --split-debug-info="build/symbols/$VERSION" --target-platform android-arm,android-arm64 --build-name "$VERSION" --build-number "$BUILD"

wait "$TESTS" || { tail -40 "$TEST_LOG"; echo "Tests failed; nothing was published." >&2; exit 1; }
trap - EXIT
tail -1 "$TEST_LOG"

rm -rf dist && mkdir dist
cp build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk dist/LTvLauncher-Enhanced-armeabi-v7a.apk
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk dist/LTvLauncher-Enhanced-arm64-v8a.apk
cp build/app/outputs/flutter-apk/app-release.apk dist/LTvLauncher-Enhanced-universal.apk
for f in dist/*.apk; do
  "$APKSIGNER" verify "$f" || { echo "$f is not signed properly; nothing was published." >&2; exit 1; }
done
(cd dist && for f in *.apk; do sha256sum "$f" > "$f.sha256"; done)
ls -la dist

echo "== publishing $TAG"
gh release create "$TAG" dist/* --repo "${RELEASE_REPO:-sudomastery/LtvLauncher}" --title "LTvLauncher Enhanced $VERSION" --generate-notes --target "$COMMIT"
echo "Published. Installed launchers will offer it within a day, or right away via Settings, Updates."
