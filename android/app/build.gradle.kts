import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.artifacts.component.ProjectComponentIdentifier

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val kotohaEvidenceRuntime = providers.gradleProperty("kotohaEvidenceRuntime")
    .map { value ->
        require(value == "true" || value == "false") {
            "kotohaEvidenceRuntime must be true or false"
        }
        value == "true"
    }
    .getOrElse(false)
val evidenceRuntimeAbis = setOf("arm64-v8a", "x86_64")

android {
    namespace = "org.kotoha.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // SDK test APIs, optional here so the app does not require test libraries.
    useLibrary("android.test.runner", false)
    useLibrary("android.test.base", false)

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    if (kotohaEvidenceRuntime) {
        sourceSets.getByName("androidTest").java.srcDir("src/evidenceRuntimeAndroidTest/java")
    }

    defaultConfig {
        buildConfigField(
            "boolean",
            "KOTOHA_EVIDENCE_RUNTIME",
            kotohaEvidenceRuntime.toString(),
        )
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.kotoha.app"
        testInstrumentationRunner = "android.test.InstrumentationTestRunner"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (kotohaEvidenceRuntime) {
            // defaultConfig filters the native ABIs that AGP configures;
            // build-type filters alone still configure every Flutter ABI.
            ndk {
                abiFilters.clear()
                abiFilters += evidenceRuntimeAbis
            }
        }
    }

    if (kotohaEvidenceRuntime) {
        externalNativeBuild {
            cmake {
                path = file("src/main/cpp/CMakeLists.txt")
                version = "3.31.5"
            }
        }
    }

    buildTypes {
        debug {
            // The model runtime is opt-in through -PkotohaEvidenceRuntime=true;
            // ordinary workspace builds neither configure nor package it.
            if (kotohaEvidenceRuntime) {
                externalNativeBuild {
                    cmake {
                        arguments += listOf(
                            "-DKOTOHA_EVIDENCE_RUNTIME=ON",
                            "-DANDROID_PLATFORM=android-35",
                        )
                    }
                }
            }
        }
        release {
            // No signing identity exists for Kotoha. Release builds are
            // intentionally unsigned; do not fall back to the public debug key,
            // which would misrepresent an installable build as signed.
            if (kotohaEvidenceRuntime) {
                externalNativeBuild {
                    cmake {
                        arguments += listOf(
                            "-DKOTOHA_EVIDENCE_RUNTIME=ON",
                            "-DANDROID_PLATFORM=android-35",
                        )
                    }
                }
            }
        }
        profile {
            if (kotohaEvidenceRuntime) {
                externalNativeBuild {
                    cmake {
                        arguments += listOf(
                            "-DKOTOHA_EVIDENCE_RUNTIME=ON",
                            "-DANDROID_PLATFORM=android-35",
                        )
                    }
                }
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Observe the graph only when the unsigned CI build itself resolves it.
providers.environmentVariable("KOTOHA_ANDROID_RUNTIME_REPORT").orNull?.let { report ->
    configurations.configureEach {
        if (name == "releaseRuntimeClasspath") {
            incoming.afterResolve {
                val rows = resolutionResult.allComponents.mapTo(sortedSetOf<String>()) { component ->
                    when (val id = component.id) {
                        is ModuleComponentIdentifier -> "module ${id.group}:${id.module}:${id.version}"
                        is ProjectComponentIdentifier -> "project ${id.buildTreePath}"
                        else -> error("Unexpected Android runtime component type")
                    }
                }
                File(report).writeText(rows.joinToString("\n", postfix = "\n"))
            }
        }
    }
}
