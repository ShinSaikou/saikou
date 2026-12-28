#!/bin/sh
# Builds the extension engine (ios/engine) into build/engine/engine.jar, which the app bundles. Runs
# as a build phase; Gradle does nothing when the code hasn't changed.
set -eu

: "${PROJECT_DIR:="$(cd "$(dirname "$0")/.." && pwd)"}"
. "$(dirname "$0")/java-home.sh"

"$PROJECT_DIR/../gradlew" --project-dir "$PROJECT_DIR/engine" --quiet --console=plain engineJar

mkdir -p "$PROJECT_DIR/build/engine"
rsync -a "$PROJECT_DIR/engine/build/app/engine.jar" "$PROJECT_DIR/build/engine/engine.jar"
