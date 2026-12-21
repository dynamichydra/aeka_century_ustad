import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services") apply false
    id("com.google.firebase.crashlytics") apply false
    // The Flutter Gradle Plugin must be applied after the Android Gradle Plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

if (file("google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
    apply(plugin = "com.google.firebase.crashlytics")
}

val signingProperties = Properties().apply {
    val propertiesFile = rootProject.file("key.properties")
    if (propertiesFile.isFile) propertiesFile.inputStream().use { load(it) }
}

fun releaseSigningValue(environmentName: String, propertyName: String): String? =
    providers.environmentVariable(environmentName).orNull?.takeIf { it.isNotBlank() }
        ?: signingProperties.getProperty(propertyName)?.takeIf { it.isNotBlank() }

val releaseStorePath = releaseSigningValue("CENTURY_ANDROID_KEYSTORE", "storeFile")
val releaseStorePassword = releaseSigningValue("CENTURY_ANDROID_STORE_PASSWORD", "storePassword")
val releaseKeyAlias = releaseSigningValue("CENTURY_ANDROID_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = releaseSigningValue("CENTURY_ANDROID_KEY_PASSWORD", "keyPassword")

val verifyReleaseSigningConfiguration = tasks.register("verifyReleaseSigningConfiguration") {
    doLast {
        check(
            releaseStorePath != null &&
                releaseStorePassword != null &&
                releaseKeyAlias != null &&
                releaseKeyPassword != null
        ) {
            "Android release signing is required. Set android/key.properties or the CENTURY_ANDROID signing environment variables."
        }
        check(rootProject.file(releaseStorePath).isFile) {
            "The configured Android release keystore does not exist."
        }
        check(!releaseKeyAlias.equals("androiddebugkey", ignoreCase = true)) {
            "The Android debug key cannot sign a release."
        }
    }
}

tasks.matching {
    it.name in setOf("validateSigningRelease", "packageRelease", "packageReleaseBundle", "signReleaseBundle")
}.configureEach {
    dependsOn(verifyReleaseSigningConfiguration)
}

@Suppress("DEPRECATION")
android {
    namespace = "com.centurydecorstudio"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.centurydecorstudio"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            storeFile = releaseStorePath?.let { rootProject.file(it) }
            storePassword = releaseStorePassword
            keyAlias = releaseKeyAlias
            keyPassword = releaseKeyPassword
        }
    }

    buildTypes {
        release {
            // Enable code shrinking, obfuscation, and optimization.
            isMinifyEnabled = true
            // Enable resource shrinking, which is performed by the Android Gradle plugin.
            isShrinkResources = true
            
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            
            signingConfig = signingConfigs.getByName("release")
        }
    }

    lint {
        checkReleaseBuilds = false
    }
}

dependencies {
    implementation("com.google.android.material:material:1.13.0")
    implementation("com.google.android.gms:play-services-auth-api-phone:18.3.1")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
