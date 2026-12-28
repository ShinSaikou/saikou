# The Java VM

Extensions are Java programs, so the iOS app carries a Java VM: Eclipse OpenJ9 with the class library
of OpenJDK 21, linked into the app. iOS lets an app run no code it makes at run time, so the VM is
built without its compiler and only interprets. The [extension engine](../engine) runs on it.

These scripts build it from the projects' own sources and put it into `ios/Embedded/`, which is
gitignored. Nothing prebuilt is downloaded except the JDK that does the compiling.

## Build

On an Apple silicon Mac with Xcode, and `brew install autoconf cmake`:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer JOBS=6
ios/vm/fetch.sh
ios/vm/build-ios.sh iphonesimulator
ios/vm/build-ios.sh iphoneos          # only needed for a real iPhone or iPad
ios/vm/package.sh
```

Each build took about two minutes on a ten-core Mac. Everything goes into `ios/build/vm`, which grows to
about 5 GB; set `VM_WORK` to use another folder. If a build stops on a javac-server
"Resource deadlock avoided", run it again with a smaller `JOBS`.

After a change to a patch, run `build-ios.sh` and `package.sh` again. `apply-patches.sh` only adds
patches that are missing, so to change one that is already applied, take it out of the source tree
first (`git -C ios/build/vm/openj9-jdk21/omr apply -R ...`).

## What is here

| File | What |
|---|---|
| `fetch.sh` | Downloads the sources at pinned commits, the JDK that compiles them, GNU make and the CUPS headers. |
| `apply-patches.sh`, `patches/` | The changes that make the VM build and run on iOS. The file name says which source tree a patch is for. |
| `build-ios.sh` | Cross-compiles the VM and the class library for `iphoneos` or `iphonesimulator`. |
| `prelink.py` | Joins the VM's libraries and the JDK's native code into one static archive, `libopenj9.a`, with a table that stands in for loading libraries by name. |
| `jlink.sh` | Makes the class library's image out of the modules the engine needs. |
| `package.sh` | Runs the last two and fills `ios/Embedded/`: the image, headers, archives, link flags and licences. |
| `tools/run-ios-tool` | Lets the build run the small iOS programs it compiles for itself on the Mac. |

## Versions

| Source | Commit | Release |
|---|---|---|
| [ibmruntimes/openj9-openjdk-jdk21](https://github.com/ibmruntimes/openj9-openjdk-jdk21) | `2e01e904eaf9` | 21.0.12.1+1 |
| [eclipse-openj9/openj9](https://github.com/eclipse-openj9/openj9) | `a1daf225f5cb` | openj9-0.61.0 |
| [eclipse-openj9/openj9-omr](https://github.com/eclipse-openj9/openj9-omr) | `ebd02d9129dc` | openj9-0.61.0 |

The JDK that compiles them, IBM Semeru 21.0.12.15, is built from the same three commits. `jlink`
insists on a matching version, so move all four together.

## Where the scripts and patches come from

They started as `jvm-ios/` in the [Oneechan runtime](https://github.com/leros1337/oneechan-runtime)
(commit `4a414a02df2d`, 2026-10-28), which did the work of porting OpenJ9 to iOS. Saikou keeps its
own copy so that the app can always be built from this repository. That project is under the
[Mozilla Public License 2.0](LICENSE), and so is everything in this folder: whoever changes these
files has to publish the changes. The licence is per file, so the rest of Saikou stays under Apache-2.0.

Changed for Saikou:

- The scripts work in `ios/build/vm`, write `ios/Embedded/` and check what they download.
- The JDK that is downloaded anyway makes the class library's image. A second build of the VM, for the
  Mac, is gone.
- The image holds only the modules that the engine and extensions refer to, plus `jdk.crypto.ec`.
- The compiler replaces the build folder's path in the binaries, because OpenJ9 notes the source file of
  every allocation, and a path in a home folder names its owner.

The VM is used under Apache-2.0, one of the licences OpenJ9 and OMR offer. The class library is under the
GNU GPL version 2 with the Classpath Exception. `package.sh` puts their texts into the app.
