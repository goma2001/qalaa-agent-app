import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // FCM (v1.2.0): applies the Firebase config from google-services.json.
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: the keystore and its passwords live OUTSIDE the project
// in ~/workspace/keystores/ (qalaa-agent-release.properties). They are never
// stored inside agent-app/. If the file is missing (e.g. CI), the release
// build is UNSIGNED (signingConfig null) — the APK is signed locally
// afterwards with the v1 keystore via apksigner. It must NOT fall back to
// the debug key: a debug-signed release would install but could never be
// replaced by a properly signed update.
val keystorePropertiesFile = file("${System.getProperty("user.home")}/workspace/keystores/qalaa-agent-release.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.qalaa.agent"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        // FCM (v1.2.0): flutter_local_notifications uses java.time APIs —
        // core library desugaring is REQUIRED (CI run #97 failed without
        // it: "requires core library desugaring to be enabled").
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    defaultConfig {
        applicationId = "com.qalaa.agent"
        // flutter_webrtc needs API 24+.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Signed only when the keystore properties exist; otherwise
            // unsigned (CI) — signed locally afterwards with apksigner.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                null
            }
            // R8 shrinks + obfuscates the Android/Java side (v1.1.6):
            // class/method names in the APK are mangled, so the app can't
            // be decompiled into readable code. The launcher activity and
            // the plugin services are declared in AndroidManifest.xml and
            // kept by R8's manifest rules plus proguard-rules.pro.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

dependencies {
    // FCM (v1.2.0): desugaring library for flutter_local_notifications.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
