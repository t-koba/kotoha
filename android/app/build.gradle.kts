import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.artifacts.component.ProjectComponentIdentifier

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val localTranslationRuntimeApi = 35
val includeRuntimeInstrumentation = providers.gradleProperty("kotohaRuntimeInstrumentation")
    .map { value ->
        require(value == "true" || value == "false") {
            "kotohaRuntimeInstrumentation must be true or false"
        }
        value == "true"
    }
    .getOrElse(false)

android {
    namespace = "org.kotoha.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    // SDK test APIs, optional here so the app does not require test libraries.
    useLibrary("android.test.runner", false)
    useLibrary("android.test.base", false)

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    if (includeRuntimeInstrumentation) {
        sourceSets.getByName("androidTest").java.srcDir("src/evidenceRuntimeAndroidTest/java")
    }

    defaultConfig {
        applicationId = "org.kotoha.app"
        buildConfigField(
            "boolean",
            "KOTOHA_RUNTIME_RESOURCE_PROBE",
            includeRuntimeInstrumentation.toString(),
        )
        testInstrumentationRunner = "android.test.InstrumentationTestRunner"
        // Keep manual workspace installability at Flutter's baseline. The
        // native translation runtime targets API 35 and its 64-bit ABIs.
        minSdk = flutter.minSdkVersion
        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_PLATFORM=android-$localTranslationRuntimeApi",
                    "-DKOTOHA_RUNTIME_RESOURCE_PROBE=$includeRuntimeInstrumentation",
                )
            }
        }
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.31.5"
        }
    }

    buildTypes {
        release {
            // No signing identity exists for Kotoha. Release builds are
            // intentionally unsigned; do not fall back to the public debug key,
            // which would misrepresent an installable build as signed.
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
