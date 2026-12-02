# The extension runtime

Saikou for iOS runs the same extensions as the Android app, inside a Java VM linked into the app.
That VM and the extension host it runs are built separately and imported into `ios/Embedded/`
(gitignored); nothing of them is committed here.

## Where it comes from

| | |
|---|---|
| Upstream | https://github.com/leros1337/oneechan-runtime |
| Pinned commit | `4a414a02df2db4d678f2c92261688399add63a7d` (`4a414a0`, 2026-10-28) |
| Local patch | `patches/0001-build-jvm-ios-map-build-paths-out-of-the-iOS-binarie.patch` |
| Licence | MPL-2.0 for the runtime's own files; the VM is Eclipse OpenJ9 and OMR (used under Apache-2.0) with the OpenJDK 21 class library (GPLv2 with the Classpath Exception) |

The runtime is not vendored. MPL-2.0 is a file-level licence: an Apache-2.0 app can ship the built
runtime as long as the runtime's files stay MPL-2.0 and their source stays public. The import copies
the components' licence and notice files (`Runtime/licenses/`) into the app bundle, and the jlinked
java.home carries the OpenJDK notices (`Runtime/jre/legal/`).

The runtime keeps its own names: the host jar is `oneechan-host.jar`, the VM options file is
`jre/lib/oneechan-jvm.options`, and the bridge class the shim binds is
`oneechan/host/embedded/EmbeddedBridge`. Renaming them is a change to the runtime, not to this app.

## The patch

OpenJ9 tags its allocations with `__FILE__`, so a VM built in a home folder carries that folder's
path (and with it the builder's user name) in every binary that links it. The patch adds
`-ffile-prefix-map=<jvm-ios folder>=jvm-ios` to the iOS compiler wrappers, so the strings read
`jvm-ios/work/...` instead. Release builds of the app check for this with
`scripts/check-home-path.sh`.

## Building it

On an Apple silicon Mac with Xcode, Homebrew's `autoconf` and `cmake`, and Xcode's Metal toolchain
component. A full build takes 15 to 40 minutes; see the runtime's `jvm-ios/README.md` for details.

```sh
git clone https://github.com/leros1337/oneechan-runtime.git
cd oneechan-runtime
git checkout 4a414a02df2db4d678f2c92261688399add63a7d
git am /path/to/saikou/ios/runtime/patches/*.patch

cd jvm-ios
./fetch-openj9.sh
./apply-openj9-patches.sh
JOBS=6 ./build-openj9-macos.sh               # the JDK that jlinks the iOS image
JOBS=6 ./build-openj9-ios.sh iphonesimulator
JOBS=6 ./build-openj9-ios.sh iphoneos
JAVA_HOME="$PWD/work/semeru21/Contents/Home" EMBEDDED_DIR="$PWD/work/openj9-embedded" ./package.sh
```

The three builds can run in parallel once the patches are applied. If the device build stops on a
javac-server "Resource deadlock avoided", run it again with `JOBS=6`.

Then import it into the app:

```sh
/path/to/saikou/ios/scripts/import-runtime.sh /path/to/oneechan-runtime/jvm-ios
```

## What the import takes

| From `jvm-ios/work/` | To `ios/Embedded/` |
|---|---|
| `openj9-embedded/jre/` | `Runtime/jre/` (bundled as `Runtime/jre`) |
| `openj9-embedded/host/oneechan-host.jar` | `Runtime/oneechan-host.jar` (bundled) |
| `openj9-embedded/licenses/` | `Runtime/licenses/` (bundled) |
| `openj9-ios/<platform>/prelinked/libopenj9.a` | `lib/<platform>/libopenj9.a` (linked with `-force_load`) |
| `openj9-jdk21/build/<conf>/support/modules_include/java.base/jni.h`, `darwin/jni_md.h` | `include/` (for the shim) |
| `openj9-ios/<platform>/prelinked/link-flags.txt` | `jvm.xcconfig`, written by the script with paths relative to `$(PROJECT_DIR)` |

The runtime's own `openj9-embedded/jvm.xcconfig` is never copied: it names the archives by absolute
path.
