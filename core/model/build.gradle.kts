plugins {
    alias(libs.plugins.saikou.kmp.library)
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    android {
        namespace = "com.shinsaikou.core.model"
    }

    compilerOptions {
        freeCompilerArgs.add("-Xexpect-actual-classes")
    }

    sourceSets {
        // Entries, chapters and the reader's enums, as every module and the iOS app name them.
        commonMain.dependencies {
            api(libs.kotlinx.coroutines.core)
            api(libs.kotlinx.serialization.json)
        }
        androidMain.dependencies {
            // Only for @Immutable; no Compose code is compiled into this module.
            compileOnly(project.dependencies.platform(libs.androidx.compose.bom))
            compileOnly(libs.androidx.compose.runtime)
        }
    }
}
