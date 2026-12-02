# Saikou for iPhone and iPad

A SwiftUI app that runs the same extensions as the Android app, in a Java VM embedded in the app.
This is the first step: the app's shell (Library, Updates, History, Browse and More) and the
extension runtime behind it. More > Extension runtime shows whether the runtime is running.

## What is here

| Path | What |
|---|---|
| `project.yml` | The XcodeGen spec. `Saikou.xcodeproj` is generated from it and never committed. |
| `SaikouJVM/` | The JNI shim (C): boots the VM on a thread of its own, registers the host's natives, and passes requests, replies, events and HTTP between the app and the host. |
| `SaikouRuntime/` | The Swift API: `ExtensionHost` (start, typed calls, events, cancellation), `HostNetwork` (extension HTTP over URLSession) and the Codable types of the host's JSON-RPC. |
| `Saikou/` | The app: tabs, placeholders, and the Extension runtime page. |
| `SaikouTests/` | Unit tests, hosted by the app so that they have the runtime. |
| `runtime/` | Where the runtime comes from, its pinned version, the local patch, and how to build it. |
| `scripts/import-runtime.sh` | Copies a built runtime into `Embedded/` (gitignored). |
| `scripts/check-home-path.sh` | Checks build output for the builder's home folder or user name. |

## Build and run

You need an Apple silicon Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). The app targets iOS 26.

1. Build the runtime (see `runtime/RUNTIME.md`) and import it:

   ```sh
   ios/scripts/import-runtime.sh /path/to/oneechan-runtime/jvm-ios
   ```

2. Generate the project:

   ```sh
   cd ios && xcodegen generate
   ```

3. Open `ios/Saikou.xcodeproj` and run the Saikou scheme on an iPhone or iPad simulator, or build from
   the command line:

   ```sh
   xcodebuild build -project ios/Saikou.xcodeproj -scheme Saikou \
     -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'
   ```

Launching with the argument `-SaikouOpenRuntimeStatus YES` opens More > Extension runtime directly.

Device builds are unsigned for now:

```sh
xcodebuild build -project ios/Saikou.xcodeproj -scheme Saikou -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
```

Release builds keep build paths out of the binary. Check a build with:

```sh
ios/scripts/check-home-path.sh path/to/Saikou.app
```

## Tests

```sh
xcodebuild test -project ios/Saikou.xcodeproj -scheme Saikou \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'
```

- Without the VM: request and response header rules, Set-Cookie splitting, error codes, status
  phrases, the VM options file, and the JSON types.
- With the VM, offline: boot (once per process, shared by every test), `host.hello`, `host.init`,
  the host's errors, and a call from a cancelled task.
- With the VM and the network, only when asked for: add an extension repo, install one extension from it, then
  popular, details and chapters, pages and an image, and cancel an image request in flight. Run them
  with:

  ```sh
  TEST_RUNNER_SAIKOU_TEST_REPO_URL=<repo index URL> TEST_RUNNER_SAIKOU_TEST_PACKAGE=<package name> \
    xcodebuild test -project ios/Saikou.xcodeproj -scheme Saikou \
    -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'
  ```

## How the runtime fits together

- The VM is OpenJ9, interpreter only, linked into the app's executable. It can be created once per
  process, so `ExtensionHost.start()` boots it once and every later call returns the same host. A
  start that fails before the VM exists (a missing runtime in the bundle) may be retried.
- The app starts the runtime in the background at launch; no screen waits for it.
- Calls go to the host as JSON-RPC from one thread with a 4 MB stack. Replies, events and the host's
  HTTP requests come back on the VM's threads, inside an autorelease pool.
- Cancelling the Swift task of a call sends `rpc.cancel` to the host and throws `CancellationError`.
  When the host then gives up an HTTP request, its URLSession task is cancelled too.
- Extension HTTP goes through URLSession with no redirects, cookies, cache or credential storage of
  its own: the host's OkHttp owns all of those.
- The VM must sit in the main executable, so the app target turns off Xcode's debug dylib
  (`ENABLE_DEBUG_DYLIB = NO`) and dead-code stripping. SwiftUI previews of the app target need the
  debug dylib and don't work for now.
