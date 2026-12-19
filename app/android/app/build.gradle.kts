import java.io.FileInputStream
import java.util.Properties

// Release signing material. Kept out of the repo entirely (see
// docs/06-operations/release-signing.md): `key.properties` is gitignored and
// points at a keystore stored outside the working tree. When it is absent —
// a fresh clone, CI, any machine that has no business signing a release — the
// release build falls back to the debug key so `flutter run --release` still
// works locally. That fallback must never reach a store: Play rejects
// debug-signed uploads, which is exactly the bug this replaces.
val keystorePropertiesFile: File = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKeystore: Boolean = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // com.snoutbook.app since 2026-12-18, the iOS bundle id (decision log
    // 2026-11-13). Play fixes the id at the first upload; it was never uploaded
    // as com.pawid.pawid. No google-services plugin: Android has no push yet
    // (ADR-0049), and Firebase runs only the old-account claim, which passes
    // its options from firebase_options.dart.
    namespace = "com.snoutbook.app"
    // Google Play requires targetSdk 36 (Android 16) for new apps and updates
    // since 2026-08-31; android-release.yml fails the build below it.
    compileSdk = maxOf(36, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.snoutbook.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Firebase Android SDK (auth/firestore) requires API 23+.
        minSdk = maxOf(23, flutter.minSdkVersion)
        targetSdk = maxOf(36, flutter.targetSdkVersion)
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasReleaseKeystore) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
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
