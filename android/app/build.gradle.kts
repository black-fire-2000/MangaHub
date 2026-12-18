import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("keystore.properties")
val hasKeystore = keystorePropertiesFile.exists()
if (hasKeystore) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.ahmed.mangahub"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ahmed.mangahub"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Direct-delivery APK is arm64-v8a only (Ahmed's phone).
        // Chosen here in Gradle so AGP packs a clean single-arch APK;
        // never strip ABIs by re-zipping the built APK (that deflates
        // resources.arsc and Android rejects the install).
        ndk {
            abiFilters += "arm64-v8a"
        }
    }

    signingConfigs {
        if (hasKeystore) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    // direct = GitHub/tوزيع مباشر (فيه محدّث Delta وصلاحية التثبيت)،
    // play = Google Play (بلا صلاحية تثبيت؛ Play يحدّث بنفسه).
    packaging {
        jniLibs {
            // abiFilters وحده لا يحذف مكتبات إضافات Flutter لكل المعماريات
            // (ظهرت armeabi-v7a/x86_64 في بناء direct) — استبعاد صريح.
            excludes += listOf(
                "lib/armeabi-v7a/**",
                "lib/x86/**",
                "lib/x86_64/**",
            )
        }
    }

    flavorDimensions += "dist"
    productFlavors {
        create("direct") { dimension = "dist" }
        create("play") { dimension = "dist" }
    }

    buildTypes {
        release {
            signingConfig = if (hasKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
            // قواعد حفظ JNI جاهزة لو فُعّل R8 لاحقًا (ApkPatch).
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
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

dependencies {
    implementation("androidx.biometric:biometric:1.1.0")
    // Start.io (v1.4.0): بانر + مكافأة اختيارية فقط، بلا Splash/Return.
    implementation("com.startapp:inapp-sdk:5.5.2")
}
