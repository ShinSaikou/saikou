# Sourced by the build phases that run Gradle: finds a JDK and exports JAVA_HOME.
# Xcode started from the Finder has none of the shell's variables.
if [ -z "${JAVA_HOME:-}" ]; then
  for home in "$(/usr/libexec/java_home -v 17+ 2>/dev/null || true)" /opt/homebrew/opt/openjdk*/libexec/openjdk.jdk/Contents/Home; do
    if [ -x "$home/bin/java" ]; then JAVA_HOME="$home"; break; fi
  done
  [ -n "${JAVA_HOME:-}" ] || { echo "error: a JDK 17 or later is needed for the Kotlin code. Set JAVA_HOME." >&2; exit 1; }
  export JAVA_HOME
fi
