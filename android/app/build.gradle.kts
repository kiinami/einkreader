import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Load an optional stable signing config from android/key.properties if present.
// CI writes this file from GitHub secrets; locally it's absent, so the build
// falls back to the debug keystore (~/.android/debug.keystore). A stable key
// lets Obtainium update the app in place; with a per-runner debug key each
// release installs but cannot replace the previous one. See docs/android-release.md.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.xdamman.einkreader"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    // Some locked-down e-ink installers (iFLYTEK AINOTE) reject the modern
    // uncompressed/page-aligned native-lib layout as "package appears to be
    // invalid". Force the legacy layout: compressed .so + extractNativeLibs=true.
    // This was THE fix for the AINOTE 2 install failure. See docs/android-release.md.
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.xdamman.einkreader"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        // Pin the target to Android 14 (API 34) instead of Flutter's bleeding-edge
        // default (API 36 / Android 16). Locked-down e-ink firmwares (iFLYTEK
        // AINOTE 2 runs Android 14) can reject an APK that targets an SDK newer
        // than the device as "invalid". See docs/android-release.md.
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        getByName("debug") {
            // Force the legacy v1 (JAR) signature on in addition to v2/v3. AGP
            // drops v1 by default when minSdk >= 24, but some locked-down e-ink
            // firmwares (e.g. iFLYTEK) reject v2/v3-only APKs as "invalid".
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
        }
        if (keystorePropertiesFile.exists()) {
            create("release") {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    // Signing is chosen per flavor (below), not per build type: a build
    // type's signing config would override the flavor's.
    buildTypes {
        release {
            signingConfig = null
        }
    }

    // One distribution channel: the sideload APK published on GitHub Releases
    // (installed by Obtainium or manually). Its src/github manifest adds
    // REQUEST_INSTALL_PACKAGES for the in-app self-update; the app id stays
    // com.xdamman.einkreader so existing installs keep updating. Build with
    // `flutter build apk --flavor github` — a plain build fails by design.
    flavorDimensions += "distribution"
    productFlavors {
        create("github") {
            dimension = "distribution"
            // The stable sideload key (android/key.properties) when present,
            // otherwise the local/CI debug key so a build still works.
            signingConfig = if (keystorePropertiesFile.exists())
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
