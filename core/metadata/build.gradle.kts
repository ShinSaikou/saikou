plugins {
    alias(libs.plugins.saikou.kmp.library)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.metro)
}

kotlin {
    android {
        namespace = "com.shinsaikou.core.metadata"
    }

    sourceSets {
        // A standalone leaf: the ComicInfo and MangaDetails models plus the shared XML instance.
        commonMain.dependencies {
            api(libs.xmlutil.core)
            api(libs.xmlutil.serialization)
            implementation(libs.kotlinx.serialization.json)
        }
        // xmlutil's reader on Android's pull parser, which the app has always had through this module.
        androidMain.dependencies {
            api(libs.xmlutil.core.android)
        }
    }
}
