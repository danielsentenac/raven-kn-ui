import java.security.KeyStore
import java.security.MessageDigest
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The key that signs the release APK, from android/key.properties (not in git):
// storeFile, storePassword, keyAlias, keyPassword. Android installs an update over
// the application, keeping its settings, only when it is signed with the same key.
val keyProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

// The release key must be the one of tool/apk_signer.sha256 (the certificate of the
// installed applications). A release build with another key, or without key.properties,
// fails here before anything is compiled: it never falls back to a debug key. Returns
// what is wrong, or null.
fun releaseKeyProblem(): String? {
    val pinned = rootProject.file("../tool/apk_signer.sha256").readText().trim()
    val path = keyProperties.getProperty("storeFile")
        ?: return "android/key.properties is missing or names no storeFile"
    val store = file(path)
    if (!store.isFile) return "the keystore $path of android/key.properties does not exist"
    val keys = KeyStore.getInstance(KeyStore.getDefaultType())
    try {
        store.inputStream().use { keys.load(it, (keyProperties.getProperty("storePassword") ?: "").toCharArray()) }
    } catch (e: Exception) {
        return "the keystore $path cannot be read with the storePassword of android/key.properties (${e.message})"
    }
    val alias = keyProperties.getProperty("keyAlias")
    val certificate = keys.getCertificate(alias) ?: return "the keystore $path has no key named $alias"
    val got = MessageDigest.getInstance("SHA-256").digest(certificate.encoded)
        .joinToString("") { "%02x".format(it) }
    return if (got == pinned) null
    else "the key of $path has the certificate $got, the installed applications have $pinned"
}

gradle.taskGraph.whenReady {
    val release = allTasks.any {
        it.project == project && it.name.endsWith("Release") &&
            (it.name.startsWith("assemble") || it.name.startsWith("package") || it.name.startsWith("bundle"))
    }
    if (release) releaseKeyProblem()?.let {
        throw GradleException(
            "Release APK refused: $it.\n" +
                "This build is reading the wrong keystore: find out why (another machine, a sandbox " +
                "without the home directory, key.properties edited) and give it the right one.\n" +
                "Do NOT change tool/apk_signer.sha256 to make this pass: an APK signed with another " +
                "key cannot update the installed applications. See \"Signing key\" in README.md."
        )
    }
}

android {
    namespace = "org.ravenkn.raven_kn_logbook"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // asked by flutter_local_notifications
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.ravenkn.raven_kn_logbook"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyProperties.getProperty("storeFile") != null) {
            create("release") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // no fallback to a debug key: without android/key.properties the build fails above
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
