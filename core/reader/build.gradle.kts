plugins {
    alias(libs.plugins.saikou.kmp.library)
    alias(libs.plugins.metro)
}

kotlin {
    android {
        namespace = "com.shinsaikou.core.reader"
    }

    compilerOptions {
        freeCompilerArgs.add("-Xexpect-actual-classes")
    }

    // The iOS app links this one framework; `ios/scripts/build-shared.sh` builds it from Xcode.
    listOf(iosArm64(), iosSimulatorArm64()).forEach { target ->
        target.binaries.framework {
            baseName = "SaikouShared"
            isStatic = true
            export(project(":core:model"))
        }
    }

    sourceSets {
        // The reader's logic with no view in it: chapters, pages, the state machine, the order of
        // the pages and the tap zones. The Android viewers in :reader and the iOS ones run on it.
        commonMain.dependencies {
            api(project(":core:model"))
        }
        // Shared with :reader's own tests, which compile the same folder.
        commonTest {
            kotlin.srcDir("src/commonTestFakes/kotlin")
        }
        androidMain.dependencies {
            // Only for @Immutable, which :core:model names; no Compose code is compiled here.
            compileOnly(project.dependencies.platform(libs.androidx.compose.bom))
            compileOnly(libs.androidx.compose.runtime)
        }
    }
}
