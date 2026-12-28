#!/bin/sh
# Builds the Kotlin code the app shares with Android (:core:reader and :core:model) for the SDK and
# configuration Xcode is building, and puts SaikouShared.framework where the targets look for it.
# Runs as a build phase; Gradle does nothing when the code hasn't changed.
set -eu

root="$PROJECT_DIR/.."
case "$PLATFORM_NAME" in
  iphoneos) target=iosArm64; task=IosArm64 ;;
  iphonesimulator) target=iosSimulatorArm64; task=IosSimulatorArm64 ;;
  *) echo "error: no shared code for $PLATFORM_NAME" >&2; exit 1 ;;
esac
case "$CONFIGURATION" in
  Release) kind=release; task="linkReleaseFramework$task" ;;
  *) kind=debug; task="linkDebugFramework$task" ;;
esac

. "$(dirname "$0")/java-home.sh"
if [ -z "${ANDROID_HOME:-}" ] && ! grep -q '^sdk.dir=' "$root/local.properties" 2>/dev/null; then
  export ANDROID_HOME="$HOME/Library/Android/sdk"
fi

"$root/gradlew" --project-dir "$root" --quiet --console=plain ":core:reader:$task"

out="$SHARED_FRAMEWORK_DIR"
mkdir -p "$out"
rsync -a --delete "$root/core/reader/build/bin/$target/${kind}Framework/SaikouShared.framework" "$out/"
