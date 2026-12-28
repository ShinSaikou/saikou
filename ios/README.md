# Saikou for iPhone and iPad

A SwiftUI manga reader for iOS 26 and later. The embedded Java VM runs third-party extensions.

- Use **Library > ⋮ > Import comic** to copy a CBZ, ZIP of images, or unlocked PDF from Files. Removing the
  imported comic deletes only the app's copy and its reading history.
- For online reading, go to **Browse > Extensions > ⋮ > Repositories** and enter the address of a
  repository you trust. Back in Extensions, tap an extension to install it, and trust its signer if
  asked. Then open its source under **Sources**. The app comes with no repositories or extensions.
- Search **Browse > Extensions** by extension or source name, package name, website or exact
  source ID. Separate searches with commas to see matches for any of them. The filter chooses the
  languages to list. Each row shows its own install, and can be cancelled or tried again.
- Hold a title, a chapter, an update or a history row to select it. Holding another one also selects
  what lies between them. The bar then has what can be done with the selection.
- Open a title to save it to Library or read a chapter. Tap the circle on a chapter to download it, or
  swipe the chapter to bookmark it or mark it as read. **More > Settings > Library** chooses what the
  swipes do. **More > Download queue** pauses downloads and tries failed ones again. One chapter
  downloads at a time, several of its pages at once, on Wi-Fi only unless **More > Settings >
  Downloads** says otherwise. The queue goes on for a while after you leave the app, where iOS shows how
  far it is, and otherwise when the app opens again.
- **More > Settings > Downloads** also downloads new chapters and the next ones while you read, and
  deletes chapters that were read or marked as read. Categories, and bookmarked chapters, can be kept out
  of it. All of that is off until you turn it on.
- The filter button on a title filters, sorts and displays its chapters. When the source provides
  several translation groups, some can be hidden on this device. Tap the cover to see it whole, save or
  share it, or choose another picture for it.
- Tap the circular arrow in **Updates**, or pull the list down there or in Library, to check for
  chapters. **Stop** keeps completed checks. The exclamation mark lists the titles that could not be checked,
  until they can be. Several new chapters of one title share a row, which opens with a tap. The
  calendar shows estimates from recent chapter dates.
- **More > Settings > Library > Automatic library update** checks on its own every 12, 24 or 48 hours,
  and can wait for Wi-Fi or the charger. iOS chooses the moment, and an update that is due runs when the
  app is opened. **Smart update** leaves out titles with unread chapters, titles not started, completed
  ones, and those whose next release isn't due. The Updates page says how many. New chapters, updates and
  downloads that failed are told as notifications, whose content **Security and privacy** can hide.
- **History** has one row per title. A tap goes on reading, the cover opens the title, and the trash
  button takes it out of the history. Chapters stay read.
- Reading works the way it does on Android, from the same code. Tap the left or right of a page to turn
  it, swipe, or pinch and double-tap to zoom. A chapter opens without its menu, which a tap in the
  middle shows and hides. A card with the names of both chapters comes between them, and turning back
  from it returns to the page before. Turn off **Always show chapter transition** to go straight on.
- The menu's bottom row sets the reading mode and the rotation of the current title, crops borders, and
  opens the reader's settings: tap zones, scale, background, page numbers, brightness, a color filter,
  grayscale and inverted colors. **Default** follows **More > Settings > Reader** again. Drag or tap the
  dotted progress bar to change pages.
- Hold a page to share or save it, set it as the cover, or write a note on it. With a keyboard, the arrow
  and page keys turn pages, **N** and **P** change chapters, and **Esc** closes the reader.
- **Split wide pages** shows a page that is wider than high as two, or on a long strip its halves one above
  the other. **Rotate wide pages to fit** turns it instead. Sharing and saving keep the whole page.
- **Use vertical chapter navigator in** moves the chapter buttons and the progress bar to the side of the
  screen, for the reading modes you pick.
- With **More > Settings > Experimental > Two pages side by side**, the two sideways modes show two pages at
  once: in landscape, always or never. The first page and wide pages stand alone. **Shift pages** in the
  menu's bottom row moves the pairs of a title by one page.
- Not on iOS yet: scrolling by itself. iOS doesn't let apps turn pages with the volume keys.

### Appearance and layout

- **More > Settings > Appearance** offers the Android app's named color palettes, system, light and dark
  modes, an optional pure black background and navigation badges. The app uses the same
  Material icons as Android. iOS supplies the system typeface.
- **More > Categories** creates and reorders categories with one level of subcategories.
  Hold the heart of a title to change its categories, or select titles in Library.
  **More > Statistics** summarizes your library, chapters, reading time and tracking.
- **Updates > Upcoming** (the calendar icon) shows a month with a dot for each expected release and the
  titles by day, beside each other on iPad. Tap a day to get to its titles. The filter includes or
  leaves out categories. A title's hourglass tells whether and when automatic updates check it.
  With **More > Settings > Experimental > Custom update interval per entry** it also sets how often.
  Estimates and chosen intervals stay on the device.
- **Browse > Sources** lists the source used last, the pinned ones and the others, with the comics
  imported from Files as one more source. Hold a source to pin or disable it. The search icon searches
  all sources, or only the pinned ones. The filter icon chooses languages and sources. A source's menu
  has its settings and its website.
- **Browse > Migrate** moves titles to another source, one or many at once. Tick them, choose the
  sources to search and their order, and what to take along: chapters, categories, cover, downloads
  and notes. The list shows what was found for each title. Search again by hand, leave a title out,
  or migrate or copy it alone. Then **Migrate** replaces the old titles and **Copy** keeps both.
  Select titles in Library, open a title's menu, or use an update error to start from there.
- **More > Settings > Security and privacy** offers device authentication and a hidden app
  switcher preview, and notifications without their content. Enabling app lock requires device authentication.
- Tap the filter icon in **Library** for **Filter**, **Sort** and **Display**. Choose a compact,
  comfortable or cover-only grid, or a list. Set columns, badges, category counts and per-title
  reading shortcuts. Swipe sideways between categories or tap the category name.
- **More > Downloaded only** limits the library and chapter lists to offline content.
  **Incognito** saves nothing of what you read in this session: no history, no page, no read status
  and no tracker updates.

### Library and accounts

- **More > Backup** has a tab for making a backup and one for restoring one. **Create** saves a
  compressed `.tachibk` in Files, with ten choices: library entries, categories, chapters, tracking,
  reading history, entries read outside the library, app settings, extension repositories, source
  settings and private settings. The details, covers and manual order you gave a title go along.
  **Private settings** are the tracker sign-ins and what sources call private; they are off unless you
  turn them on. Repositories go along without URL credentials or query parameters. Extension
  packages, trust decisions, downloads and local comics stay on the device.
- **Restore** opens a Saikou or compatible `.tachibk`, compressed or not. It first says what the file
  holds and which sources, trackers and repositories are missing here; **Restore** in that card then
  merges it into the library, and what you had stays. The app and the Android app share the names and
  values of their settings, listed in `Saikou/Backup/AndroidSettings.swift`. Settings only the Android
  app has are kept and come back in the next backup, and ones with a value this app lacks are named in
  the report. The app lock is only restored on a phone with a passcode, and sign-ins only for services
  you aren't signed in to.
- **Install extensions** installs what the backup's sources need from the repositories you already
  had. Extensions from a repository the backup adds wait for **Install all** in the restore report.
  The report also lists failures, extensions awaiting trust and sources without an extension. To repair
  an earlier restore, use **Browse > Extensions > Install missing extensions**. Merged entries come as
  separate titles, because the app has no merged entries yet.
- **More > Data and storage** has automatic backups, CSV export and cache cleanup. Automatic backups
  are made every 12 hours unless you choose otherwise, when the app is opened and the interval has
  passed, without private settings, and the last four are kept. Deleting the app also deletes them.
  Save a copy from **Backup > Restore** to keep one outside the app.
- **More > Settings > Sync** supports Google Drive app data and HTTPS WebDAV. Use the same Google account
  and OAuth project as Android, or the same WebDAV parent folder. **Download changes** only
  pulls. **Sync now** also uploads the online library, categories, chapter progress, bookmarks,
  page notes, tracking links and history. Imported comics and downloaded pages stay local. Transfers are
  manual. The phone reads snapshots, completed exports and subsequent segments, then publishes
  verified format 4 files. It leaves server cleanup to Android. Merged groups and scanlator
  priority remain Android features. Scanlator exclusions set on iOS stay on this device.
- **More > Settings > Tracking** signs in to MyAnimeList, AniList, MangaBaka and Comick. The tracking
  button of a title opens a card for each account: tap **Add tracking** to find the title there, and the
  parts of the card to change its status, chapter, score and dates. Entries can be private on AniList and
  MangaBaka. Finished chapters are sent on their own unless **Update progress after reading** is off, and
  the same page chooses whether chapters marked as read are sent, asked about or left out. What can't be
  sent waits on the device, unless the tracker no longer has the entry. **Compare with** a tracker lists
  the titles where it and the app disagree, and changes only what you choose. Chapters marked as read in
  **Updates** or **Library** aren't sent. Tokens and WebDAV passwords are stored in Keychain.
- In **Browse**, open an HTTPS source and choose **⋮ > Open in WebView** to complete a website prompt manually.
  **Use session** asks before sharing cookies for that host with the extension. Extensions that run a
  web page of their own say that they can't on iOS yet.

## What is here

| Path | What |
|---|---|
| `project.yml` | The XcodeGen spec. `Saikou.xcodeproj` is generated from it and never committed. |
| `Saikou/` | The app: library and history, source and extension management, reader, file imports, downloads and runtime status. |
| `../core/reader`, `../core/model` | The reader's logic, in Kotlin and shared with the Android app: the order of pages, what turning one does, moving between chapters, preloading and progress. The build makes `SaikouShared.framework` out of it. |
| `Saikou/Reader/` | What the reader shows and touches, in UIKit and SwiftUI: a pager, a long strip, zoom, tap zones and controls. |
| `engine/` | The extension engine, in Kotlin and Java: installs, checks and loads Android extensions, gives them the parts of Android they use, and answers the app's calls. Becomes `engine.jar` in the app. |
| `vm/` | How the Java VM is built, its patches, and where they come from. |
| `SaikouJVM/` | The C and Objective-C between the VM and iOS: boots the VM on a thread of its own, passes calls, replies, events and HTTP, and draws images and text and runs scripts for extensions. |
| `SaikouRuntime/` | The Swift API to the engine: `ExtensionHost` (start, typed calls, events, cancellation), `HostNetwork` (extension HTTP over URLSession) and the Codable types of the calls. |
| `SaikouTests/`, `SaikouUITests/` | Unit tests, hosted by the app so that they have the VM, and UI tests. |
| `scripts/build-shared.sh`, `scripts/build-engine.sh` | Build the Kotlin parts. Xcode runs them. |
| `scripts/check-home-path.sh` | Checks build output for the builder's home folder or user name. |

## Build and run

You need an Apple silicon Mac with Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`), a JDK 17 or later and the Android SDK, which the shared Kotlin code is
built with. The app targets iOS 26.

1. Build the Java VM, once. [vm/README.md](vm/README.md) says how. It fills `ios/Embedded/`.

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

Xcode builds the shared reader code and the extension engine with Gradle as part of the app.

Launching with the argument `-SaikouOpenRuntimeStatus YES` opens More > Diagnostics > Extension runtime directly.

### Install on a paired iPhone

Build the VM for `iphoneos` first. Use an Apple development team set up in Xcode with a
provisioning profile covering the phone and app. Connect and unlock the phone, enable Developer
Mode and accept any pairing prompt. From the repository root, run:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun devicectl list devices
ios/scripts/install-iphone.sh TEAM_ID DEVICE_ID
```

The script generates the project, builds Release, signs it with Xcode, installs it and launches
Saikou. If provisioning is missing, choose your team in the Saikou app target's Signing &
Capabilities pane and run from Xcode once. Keep the same team and bundle identifier on updates.

The install script sets `SAIKOU_PERSONAL_BUILD=YES`, packaging the configured installed-app
OAuth clients from the same environment variables or local properties as Android. This includes
the Drive desktop client secret when configured. Keep that build private. Ordinary builds omit
these settings. No account tokens are copied from the build machine. Tracker client IDs may
also be entered in the app. Register the redirect `http://127.0.0.1:18796/callback` for those
clients. An existing access token can be entered in the app and must be replaced when it expires.

For an unsigned build:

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
  -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO
```

- Without the VM: request and response header rules, Set-Cookie splitting, error codes, status
  phrases, the VM options file, and the JSON types.
- With the VM, offline: boot (once per process, shared by every test), `host.hello`, `host.init`,
  the engine's errors, and a call from a cancelled task.
- The reader's logic is tested from the repository root, on a JVM and in a simulator:
  `./gradlew :core:reader:allTests`.
- `ReaderTests` turns pages in the real reader and reads the page number off the screen. It needs a
  simulator kept for tests. `TEST_RUNNER_SAIKOU_SEED_READER=1` with
  `-only-testing:SaikouTests/ReaderSeed` puts a series into its library, then
  `TEST_RUNNER_SAIKOU_UI_READER=1` with `-only-testing:SaikouUITests/ReaderTests` reads it. Seed before
  every run.
- The engine's tests run on a desktop: `./gradlew -p ios/engine test`. With `ENGINE_CORPUS` set to a
  folder of real extensions (`jar/<package>.jar`, `apk/<package>.apk`), `CorpusTest` loads each one
  and asks every source for its filters and settings, and `LinkTest` lists what they refer to that
  the engine doesn't have.
- Library tests use the Android format 4 fixture, a temporary library and in-memory storage.
  Tracker tests use simulated responses. UI tests exercise library tools on an iPhone simulator.
  On a dedicated test simulator only, set `TEST_RUNNER_SAIKOU_UI_TITLE` to an offline title
  for the reader test. Set `TEST_RUNNER_SAIKOU_UI_CATEGORY` to the first category after Default
  for the layout test. These optional tests change the test library's reading progress and
  appearance preferences, and attach screenshots to the local test results.
  Set `TEST_RUNNER_SAIKOU_UI_MISSING_SOURCE=1` on a test simulator with a saved online
  title and no extensions to check the Updates error and recovery flow.
  Set `TEST_RUNNER_SAIKOU_UI_EXTENSION_QUERY` and `TEST_RUNNER_SAIKOU_UI_EXTENSION_NAME`
  to a query and a matching available extension in the cached catalog. Set
  `TEST_RUNNER_SAIKOU_UI_RESTORE_CATALOG=1` to check the restore preview with an automatic
  backup containing a new catalog and a missing source. This test cancels at confirmation.
- With the VM and the network, only when asked for: add an extension repo, install one extension from it, then
  popular, details and chapters, pages, the first and the last image, and cancel an image request in
  flight. Run them with:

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

  `OnlineReaderTests` then reads a chapter from that source, forward and back, and compares the
  pages. Set `TEST_RUNNER_SAIKOU_UI_SOURCE` to its name and `TEST_RUNNER_SAIKOU_UI_TITLE_ONLINE` to a
  title from its first page.
