import java.security.KeyStore
import java.security.MessageDigest

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val qaSigning = providers.environmentVariable("ETF_QA_SIGNING").orNull == "true"

if (providers.gradleProperty("etfArm64Only").orNull == "true") {
    // Apply after Flutter has configured its default ABI set.
    androidComponents.finalizeDsl { android ->
        android.defaultConfig.ndk.abiFilters.apply {
            clear()
            add("arm64-v8a")
        }
    }
}

android {
    namespace = "com.example.etf_loans"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.etf_loans"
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
    }

    signingConfigs {
        if (qaSigning) {
            create("qa") {
                val path = providers.environmentVariable("ETF_QA_KEYSTORE").orNull
                val password = providers.environmentVariable("ETF_QA_STORE_PASSWORD").orNull
                require(!path.isNullOrBlank() && !password.isNullOrBlank()) {
                    "QA signing requires ETF_QA_KEYSTORE and ETF_QA_STORE_PASSWORD."
                }
                val keystore = file(path)
                val alias = "etf-loans-qa"
                val expected = rootProject.file("qa-signing.sha256").readText().trim()
                val keys = KeyStore.getInstance("PKCS12")
                keystore.inputStream().use { keys.load(it, password.toCharArray()) }
                require(keys.isKeyEntry(alias)) { "QA keystore is missing its signing key." }
                val fingerprint = MessageDigest.getInstance("SHA-256")
                    .digest(keys.getCertificate(alias).encoded)
                    .joinToString("") { "%02x".format(it) }
                require(fingerprint == expected) { "Unexpected QA signing certificate." }

                storeFile = keystore
                storeType = "PKCS12"
                storePassword = password
                keyAlias = alias
                keyPassword = password
            }
        }
    }

    buildTypes {
        debug {
            if (qaSigning) {
                signingConfig = signingConfigs.getByName("qa")
            }
        }
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
