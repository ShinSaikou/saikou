// The extension engine of the iOS app: the Android app's own extension code, compiled for the Java VM
// inside the iOS app. A build of its own, so the Android build and its CI never touch it.
pluginManagement {
    repositories {
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        mavenCentral()
        google()
        maven(url = "https://jitpack.io")
    }
    // The Android app's versions: extensions are compiled against these libraries, so both apps have
    // to offer the same ones.
    versionCatalogs {
        create("libs") { from(files("../../gradle/libs.versions.toml")) }
    }
}

rootProject.name = "saikou-engine"
