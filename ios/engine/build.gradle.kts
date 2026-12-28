import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.zip.ZipFile

plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

/**
 * What the engine shares with the Android app, file for file. These are the extension API that
 * extensions are compiled against, and the host around it: the repository client, the installer, the
 * loader, the trust store and the adapters. Nothing here is copied or changed for iOS; what the files
 * need from Android comes from `src/android`.
 */
val shared = mapOf(
    "../../extensions/src/main/kotlin" to listOf("**/*.kt"),
    "../../source-contract/src/main/kotlin" to listOf("**/*.kt"),
    "../../domain/src/main/kotlin" to listOf(
        "com/shinsaikou/domain/extension/**",
        "com/shinsaikou/domain/preferences/ExtensionsPreferences.kt",
        "tachiyomi/domain/extension/model/**",
    ),
    "../../core/model/src/commonMain/kotlin" to listOf(
        "com/shinsaikou/source/model/**",
        "tachiyomi/core/common/extensions/JsonObject.kt",
    ),
    "../../core/common/src/main/kotlin" to listOf(
        "com/shinsaikou/core/common/crash/StartMode.kt",
        "com/shinsaikou/core/common/network/Pushback.kt",
        "com/shinsaikou/core/common/network/UserCertificates.kt",
        "eu/kanade/tachiyomi/network/AndroidCookieJar.kt",
        "eu/kanade/tachiyomi/network/HttpException.kt",
        "eu/kanade/tachiyomi/network/JavaScriptEngine.kt",
        "eu/kanade/tachiyomi/network/ProgressListener.kt",
        "eu/kanade/tachiyomi/network/ProgressResponseBody.kt",
        "eu/kanade/tachiyomi/network/Requests.kt",
        "eu/kanade/tachiyomi/network/interceptor/RateLimitInterceptor.kt",
        "eu/kanade/tachiyomi/network/interceptor/SpecificHostRateLimitInterceptor.kt",
        "eu/kanade/tachiyomi/network/interceptor/UncaughtExceptionInterceptor.kt",
        "eu/kanade/tachiyomi/network/interceptor/UserAgentInterceptor.kt",
        "eu/kanade/tachiyomi/util/lang/Hash.kt",
        "tachiyomi/core/common/preference/AndroidPreference.kt",
        "tachiyomi/core/common/preference/AndroidPreferenceStore.kt",
        "tachiyomi/core/common/preference/Preference.kt",
        "tachiyomi/core/common/preference/PreferenceStore.kt",
        "tachiyomi/core/common/util/lang/CoroutinesExtensions.kt",
        "tachiyomi/core/common/util/system/LogcatExtensions.kt",
    ),
)

/** Shared folders hold files the engine leaves out, and a source folder takes all or nothing. */
val syncShared = tasks.register<Sync>("syncShared") {
    shared.forEach { (folder, files) ->
        from(folder) {
            include(files)
            // The Android app's launcher icon loader and the restore's bulk installer.
            exclude("com/shinsaikou/extensions/loader/ExtensionIcons.kt")
            exclude("com/shinsaikou/extensions/install/DefaultSourceExtensionInstaller.kt")
        }
    }
    into(layout.buildDirectory.dir("shared"))
}

sourceSets.main {
    java.srcDir("src/android/java")
    kotlin.srcDirs(syncShared, "src/android/java")
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
        optIn.addAll(
            "kotlin.time.ExperimentalTime",
            "kotlinx.coroutines.ExperimentalCoroutinesApi",
            "kotlinx.serialization.ExperimentalSerializationApi",
        )
    }
}

dependencies {
    // Annotations on the shared classes. The engine builds its objects by hand.
    compileOnly(libs.metro.runtime)

    // What extensions link against.
    implementation(libs.bundles.kotlinx.coroutines)
    implementation(libs.bundles.okhttp)
    implementation(libs.bundles.serialization)
    implementation(libs.injekt)
    implementation(libs.jsoup)
    implementation(libs.kotlinx.datetime)
    implementation(libs.okio)
    implementation(libs.rxJava)
    implementation(libs.xmlutil.core)
    implementation(libs.xmlutil.serialization)

    // Extensions that only come as an APK: their signature, and their bytecode turned into Java's.
    implementation(libs.apksig)
    implementation(libs.dex2jar)

    testImplementation(libs.junit.jupiter)
    testImplementation(libs.rhino)
    testRuntimeOnly(libs.junit.platform.launcher)
}

tasks.test {
    useJUnitPlatform()
    // A folder of real extensions to load, laid out as CorpusTest says; without it that test is skipped.
    environment("ENGINE_CORPUS", providers.environmentVariable("ENGINE_CORPUS").getOrElse(""))
    maxHeapSize = "3g"
    // As on the phone: code converted from an APK carries no stack maps for a verifier to read.
    jvmArgs("-XX:+UnlockDiagnosticVMOptions", "-XX:-BytecodeVerificationRemote")
    testLogging {
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
        showStandardStreams = true
    }
}

/** Libraries say who implements an interface in files of the same name, so theirs are joined. */
val mergeServices = tasks.register("mergeServices") {
    val libraries = configurations.runtimeClasspath.get().incoming.files
    val folder = layout.buildDirectory.dir("services")
    inputs.files(libraries)
    outputs.dir(folder)
    doLast {
        val merged = sortedMapOf<String, String>()
        libraries.filter { it.extension == "jar" }.forEach { file ->
            ZipFile(file).use { zip ->
                zip.entries().asSequence().filter { !it.isDirectory && it.name.startsWith("META-INF/services/") }.forEach { entry ->
                    val text = zip.getInputStream(entry).use { it.readBytes().decodeToString() }.trim()
                    merged.merge(entry.name, text) { first, next -> "$first\n$next" }
                }
            }
        }
        folder.get().asFile.deleteRecursively()
        merged.forEach { (name, text) -> folder.get().file(name).asFile.apply { parentFile.mkdirs() }.writeText("$text\n") }
    }
}

/** The one file the app bundles: the engine and every library, which are also what extensions run on. */
tasks.register<Jar>("engineJar") {
    archiveFileName = "engine.jar"
    destinationDirectory = layout.buildDirectory.dir("app")
    // The engine's own classes come first: two of them take the place of OkHttp's.
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
    from(sourceSets.main.map { it.output })
    from(mergeServices)
    from(configurations.runtimeClasspath.get().incoming.files.elements.map { files -> files.map(::zipTree) }) {
        exclude("META-INF/services/**", "META-INF/versions/**", "META-INF/maven/**", "META-INF/proguard/**", "META-INF/com.android.tools/**")
        exclude("META-INF/*.kotlin_module", "META-INF/*.version", "META-INF/MANIFEST.MF", "META-INF/INDEX.LIST", "module-info.class")
        exclude("META-INF/**/verification.properties")
        // Libraries for desktops and servers.
        exclude("jni/**", "native/**", "**/*.so", "**/*.dylib", "**/*.jnilib", "**/*.dll")
    }
    isPreserveFileTimestamps = false
    isReproducibleFileOrder = true
}
