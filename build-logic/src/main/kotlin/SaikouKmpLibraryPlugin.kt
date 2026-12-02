import com.android.build.api.dsl.KotlinMultiplatformAndroidLibraryTarget
import org.gradle.api.DefaultTask
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.api.provider.ListProperty
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.options.Option
import org.gradle.api.tasks.testing.Test
import org.gradle.kotlin.dsl.configure
import org.gradle.kotlin.dsl.dependencies
import org.gradle.kotlin.dsl.named
import org.gradle.kotlin.dsl.register
import org.gradle.kotlin.dsl.withType
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.dsl.KotlinMultiplatformExtension
import org.jetbrains.kotlin.gradle.targets.native.tasks.KotlinNativeSimulatorTest
import saikou.gradle.configurations.addBaseOptIns
import saikou.gradle.extensions.alias
import saikou.gradle.extensions.configureTest
import saikou.gradle.extensions.libs
import saikou.gradle.extensions.plugins

/**
 * A Kotlin Multiplatform library the Android app and the iOS app share: the Android target set up
 * as `saikou.android.base` sets up an Android module, plus `iosArm64` and `iosSimulatorArm64`.
 *
 * Code goes in `commonMain`, `androidMain` and `iosMain`. Tests go in `commonTest`, which runs on the
 * Android host and on the iOS simulator, and in `androidHostTest` for JVM-only tests (JUnit 5).
 * The module names its namespace in `kotlin { android { namespace = "..." } }`.
 *
 * AGP 9's `com.android.kotlin.multiplatform.library` has no build variants and no `compileOptions`,
 * so `saikou.android.base` cannot be reused; this plugin repeats its settings in the KMP DSL.
 */
@Suppress("UNUSED")
class SaikouKmpLibraryPlugin : Plugin<Project> {
    override fun apply(target: Project): Unit = with(target) {
        plugins {
            alias(libs.plugins.kotlin.multiplatform)
            alias(libs.plugins.android.kotlin.multiplatform.library)
        }
        configureTest()

        val javaVersion = libs.versions.java.get()
        extensions.configure<KotlinMultiplatformExtension> {
            // AGP registers the Android target on the kotlin extension as `android`; `androidLibrary`
            // is the deprecated name for the same target.
            extensions.configure<KotlinMultiplatformAndroidLibraryTarget>("android") {
                compileSdk = libs.versions.android.sdk.compile.get().toInt()
                minSdk = libs.versions.android.sdk.min.get().toInt()
                enableCoreLibraryDesugaring = true
                // Off unless asked for, unlike an Android library's unit tests.
                withHostTest {}
                compilerOptions {
                    jvmTarget.set(JvmTarget.fromTarget(javaVersion))
                }
            }
            iosArm64()
            iosSimulatorArm64()

            compilerOptions {
                addBaseOptIns()
            }

            sourceSets.getByName("commonTest").dependencies {
                implementation(libs.kotlin.test)
                implementation(libs.kotest.assertions)
            }
            // saikou.android.base's test dependencies, plus the JUnit 5 binding of kotlin.test, which
            // commonTest's @Test resolves to on the JVM.
            sourceSets.getByName("androidHostTest").dependencies {
                implementation(libs.kotlin.test.junit5)
                implementation(libs.bundles.test)
                runtimeOnly(libs.junit.platform.launcher)
            }
        }

        dependencies {
            add("coreLibraryDesugaring", libs.android.desugar)
        }

        // CI and tools/ci/gate.sh run every module's unit tests as `testDebugUnitTest`. A multiplatform
        // Android library has no variants, so AGP calls its host test task testAndroidHostTest and
        // nothing would answer to the old name: these tests would drop out of both without a failure.
        val hostTestAlias = tasks.register<HostTestAlias>("testDebugUnitTest") {
            group = "verification"
            description = "Runs the Android host tests under the name CI and gate.sh use for unit tests."
            dependsOn("testAndroidHostTest")
        }
        // `--tests` is set on the alias from the command line, after configuration, so it reaches
        // the host test task once the task graph is known. This keeps
        // `:module:testDebugUnitTest --tests <pattern>` working as it does in an Android module.
        gradle.taskGraph.whenReady {
            if (!hasTask(hostTestAlias.get())) return@whenReady
            val patterns = hostTestAlias.get().testPatterns.get()
            if (patterns.isEmpty()) return@whenReady
            tasks.named<Test>("testAndroidHostTest").get().filter {
                patterns.forEach { includeTestsMatching(it) }
            }
        }

        // `-Psaikou.ios.simulator=<name or UDID>` picks the simulator the iOS tests run on, so a run
        // can use one made for it and leave the others alone. Without it, Kotlin picks its default.
        providers.gradleProperty("saikou.ios.simulator").orNull?.let { simulator ->
            tasks.withType<KotlinNativeSimulatorTest>().configureEach {
                device.set(simulator)
            }
        }
    }
}

/** `testDebugUnitTest` in a multiplatform module: runs testAndroidHostTest and takes its `--tests`. */
abstract class HostTestAlias : DefaultTask() {
    @get:Internal
    @get:Option(option = "tests", description = "Runs only the host tests matching this pattern. May be repeated.")
    abstract val testPatterns: ListProperty<String>
}
