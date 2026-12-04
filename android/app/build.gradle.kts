import java.util.Properties
import java.io.FileInputStream
plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.alive.alivengandroidapp"
    compileSdk = maxOf(flutter.compileSdkVersion, 35)
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Application ID for the ALIVE Nigeria Android app
        applicationId = "com.alive.alivengandroidapp"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = maxOf(flutter.targetSdkVersion, 35)
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true

        // Ensure 32-bit and 64-bit ABIs are packaged for broadest device support.
        // Play Store / AAB will auto-deliver only the matching ABI to each device.
        // armeabi-v7a = 32-bit ARM (budget phones, Nokia G20 fallback)
        // arm64-v8a   = 64-bit ARM (most modern smartphones)
        // x86_64      = 64-bit Intel/AMD (emulators, Chromebooks)
        ndk {
            abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a", "x86_64"))
        }
    }

    packaging {
        jniLibs {
            // Set to true so 32-bit ARM devices (e.g. Nokia G20 with MediaTek Helio G35)
            // can cleanly extract native libraries on install without 16KB/4KB mmap alignment failures.
            useLegacyPackaging = true
        }
    }



    val keystoreProperties = Properties()
    val keystorePropertiesFile = rootProject.file("key.properties")
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    } else {
        // Load from environment variables if key.properties is absent
        val env = System.getenv()
        if (env["ANDROID_STORE_FILE"] != null) {
            keystoreProperties.setProperty("storeFile", env["ANDROID_STORE_FILE"])
        }
        if (env["ANDROID_STORE_PASSWORD"] != null) {
            keystoreProperties.setProperty("storePassword", env["ANDROID_STORE_PASSWORD"])
        }
        if (env["ANDROID_KEY_ALIAS"] != null) {
            keystoreProperties.setProperty("keyAlias", env["ANDROID_KEY_ALIAS"])
        }
        if (env["ANDROID_KEY_PASSWORD"] != null) {
            keystoreProperties.setProperty("keyPassword", env["ANDROID_KEY_PASSWORD"])
        }
    }

    signingConfigs {
        create("release") {
            val storeFilePath = keystoreProperties.getProperty("storeFile")
            if (storeFilePath != null) {
                storeFile = rootProject.projectDir.parentFile.resolve(storeFilePath)
            }
            storePassword = keystoreProperties.getProperty("storePassword")
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            enableV1Signing = true
            enableV2Signing = true
        }
    }

    buildTypes {
        release {
            val hasSigning = keystoreProperties.getProperty("storeFile") != null
            if (!hasSigning) {
                throw org.gradle.api.GradleException(
                    "Release signing configuration missing! Provide android/key.properties or ANDROID_KEYSTORE_PATH/PASSWORD env vars."
                )
            }
            signingConfig = signingConfigs.getByName("release")
            // R8 code shrinking + resource shrinking (Play Console "App optimization").
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            ndk {
                // Upload native debug symbols to Play Console for meaningful crash traces.
                // "SYMBOL_TABLE" includes function names; "FULL" adds line numbers but is larger.
                debugSymbolLevel = "SYMBOL_TABLE"
            }
        }
    }
}

flutter {
    source = "../.."
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.activity:activity-ktx:1.10.1")
    implementation("com.google.android.gms:play-services-auth:21.4.0")
    implementation("androidx.multidex:multidex:2.0.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
configurations.all {
    exclude(group = "androidx.media3", module = "media3-exoplayer-rtsp")
}
    // packaging options not used; resolved native lib duplication by removing conflicting plugin
