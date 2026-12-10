import com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension
import com.google.gms.googleservices.GoogleServicesPlugin.MissingGoogleServicesStrategy
import java.net.URI
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.cert.X509Certificate
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
}

googleServices {
    missingGoogleServicesStrategy = MissingGoogleServicesStrategy.IGNORE
}

val qaSigning = providers.environmentVariable("ETF_QA_SIGNING").orNull == "true"
val releaseKeystore = providers.environmentVariable("ETF_RELEASE_KEYSTORE").orNull
val dartDefines = providers.gradleProperty("dart-defines").orElse("")
tasks.configureEach {
    if (name == "preReleaseBuild") {
        doFirst {
            check(!releaseKeystore.isNullOrBlank() && !qaSigning) {
                "Android release requires separate production signing and ETF_QA_SIGNING disabled."
            }
            val defines = dartDefines.get().split(',').filter { it.isNotEmpty() }
                .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8).split('=', limit = 2) }
            val apiUrl = defines.singleOrNull { it.first() == "API_BASE_URL" }?.getOrNull(1)
            val api = apiUrl?.let { runCatching { URI(it) }.getOrNull() }
            check(defines.singleOrNull { it.first() == "ETF_ENV" }?.getOrNull(1) == "production" &&
                api != null && api.scheme == "https" && api.host != null && api.rawUserInfo == null &&
                api.host.lowercase() !in setOf("localhost", "127.0.0.1", "[::1]", "10.0.2.2") &&
                api.rawPath.isEmpty() && api.rawQuery == null && api.rawFragment == null &&
                api.port <= 65535
            ) { "Android release requires ETF_ENV=production and an explicit HTTPS API origin." }
            val fixtureFlags = setOf("USE_MOCK_AUTH", "SYNTHETIC_LOAN_ACCEPTANCE",
                "SYNTHETIC_LOAN_SERVICING", "SYNTHETIC_PAYMENTS")
            check(defines.none { it.first() in fixtureFlags && it.getOrNull(1) != "false" }) {
                "Android release cannot enable mock authentication or synthetic borrower features."
            }
            check(defines.none { it.first() in setOf("ETF_CRASHLYTICS_ENABLED", "ETF_CRASHLYTICS_TEST") && it.getOrNull(1) != "false" }) {
                "Android release cannot enable Crashlytics QA collection or crash testing."
            }
        }
    }
}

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
        if (!releaseKeystore.isNullOrBlank()) {
            create("production") {
                val password = providers.environmentVariable("ETF_RELEASE_STORE_PASSWORD").orNull
                val alias = providers.environmentVariable("ETF_RELEASE_KEY_ALIAS").orNull
                val expected = providers.environmentVariable("ETF_RELEASE_SIGNING_SHA256").orNull
                require(!password.isNullOrBlank() && !alias.isNullOrBlank() &&
                    expected?.matches(Regex("[0-9a-fA-F]{64}")) == true
                ) { "Configure the production keystore password, key alias and approved SHA-256 fingerprint." }
                val keystore = file(releaseKeystore)
                val keys = KeyStore.getInstance("PKCS12")
                keystore.inputStream().use { keys.load(it, password.toCharArray()) }
                val certificate = keys.getCertificate(alias) as? X509Certificate
                require(certificate != null && keys.getKey(alias, password.toCharArray()) is PrivateKey) {
                    "Production keystore must contain the configured private signing key and certificate."
                }
                certificate.checkValidity()
                val fingerprint = MessageDigest.getInstance("SHA-256").digest(certificate.encoded)
                    .joinToString("") { "%02x".format(it) }
                require(fingerprint.equals(expected, ignoreCase = true) &&
                    fingerprint != rootProject.file("qa-signing.sha256").readText().trim() &&
                    !certificate.subjectX500Principal.name.contains("CN=Android Debug", ignoreCase = true)
                ) { "Production signing requires the approved certificate and rejects Android debug and ETF QA certificates." }
                storeFile = keystore
                storeType = "PKCS12"
                storePassword = password
                keyAlias = alias
                keyPassword = password
            }
        }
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
        configureEach {
            configure<CrashlyticsExtension> {
                mappingFileUploadEnabled = false
            }
        }
        debug {
            if (qaSigning) {
                signingConfig = signingConfigs.getByName("qa")
            }
        }
        release {
            signingConfig = signingConfigs.findByName("production")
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
