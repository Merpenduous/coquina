import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Coquina (Flutter). Same application id as the Kotlin app it replaces on the Play listing:
// digital.bluegrass.coquina, debug builds digital.bluegrass.coquina.dev.

// ---- Firebase (Phase 6) ----
// google-services.json (git-ignored) is a COPY of the Kotlin app's Claude\android\app\google-services.json: project
// recipe-14bb2, both app ids (digital.bluegrass.coquina and .dev), so debug, profile and release all find their app.
// Never `flutterfire configure` (it can register apps). Like the Kotlin app, the plugin is applied only when the file
// is present, so a fresh clone still builds (Firebase then stays off and the app runs signed out on its fakes); but a
// release artifact without it fails below, since a Play build without Firebase would ship with sync and sign-in dead.
val hasGoogleServices: Boolean = file("google-services.json").exists()
if (hasGoogleServices) {
    apply(plugin = "com.google.gms.google-services")
}

// ---- Release signing (ported from Claude\android\app\build.gradle.kts) ----
// keystore.properties (git-ignored, next to this android\ folder's settings.gradle.kts) names the upload keystore
// (storeFile, keyAlias) and the DPAPI secret that holds its password (passwordSecret). It holds no password.
// - The password is looked up ONLY when a release artifact is asked for, so debug builds and tests never shell out
//   to PowerShell and never need the keystore.
// - A release package/bundle without the upload key FAILS with a clear message. It never falls back to the debug key
//   (the Flutter template does; an .aab signed with the debug key is rejected by Play, too late to find out).
// -Pcoquina.keystoreProperties=<path> points at another properties file (used to check the failure path).
val keystoreFile: File = (findProperty("coquina.keystoreProperties") as String?)?.let { file(it) }
    ?: rootProject.file("keystore.properties")
val keystoreProps: Properties = Properties().also { props ->
    if (keystoreFile.exists()) keystoreFile.inputStream().use { props.load(it) }
}
fun uploadKeyPassword(): String? {
    System.getenv("COQUINA_KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }?.let { return it }
    val name = keystoreProps.getProperty("passwordSecret") ?: return null
    val blob = File(System.getProperty("user.home"), ".claude/secrets/$name.dpapi")
    if (!blob.exists()) return null
    val script = "\$s = Get-Content -LiteralPath '${blob.absolutePath}' -Raw | ConvertTo-SecureString; " +
        "\$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(\$s); " +
        "[Console]::Out.Write([Runtime.InteropServices.Marshal]::PtrToStringBSTR(\$b))"
    return runCatching {
        providers.exec { commandLine("powershell", "-NoProfile", "-NonInteractive", "-Command", script) }
            .standardOutput.asText.get().trim()
    }.getOrNull()?.takeIf { it.isNotEmpty() }
}

/**
 * Was a release ARTIFACT asked for (assembleRelease, bundleRelease, installRelease, ...)? Lifecycle tasks that build
 * one (build, assemble, bundle) count too. `flutter build apk` runs assembleRelease and `flutter build appbundle` runs
 * bundleRelease, so both match. Unit tests, lint and compile tasks for release do not need the key.
 */
fun isReleaseArtifactTask(name: String): Boolean =
    !name.contains("UnitTest", ignoreCase = true) && !name.contains("AndroidTest", ignoreCase = true) &&
        Regex("^(assemble|bundle|package|install|sign|publish)\\w*Release\\w*$", RegexOption.IGNORE_CASE).matches(name)
val releaseRequested: Boolean = gradle.startParameter.taskNames.any { raw ->
    val name = raw.substringAfterLast(':')
    isReleaseArtifactTask(name) || name in setOf("assemble", "build", "bundle")
}
/** Android Studio's "Generate Signed Bundle" injects its own signing; leave that alone. */
val ideInjectedSigning: Boolean = providers.gradleProperty("android.injected.signing.store.file").isPresent

/** Null when the upload key is unusable; the (store path, password) pair otherwise. */
val uploadSigning: Pair<String, String>? by lazy {
    val storePath = keystoreProps.getProperty("storeFile")
    when {
        !keystoreFile.exists() -> null
        storePath == null -> null
        !file(storePath).exists() -> null
        else -> uploadKeyPassword()?.let { storePath to it }
    }
}
/** Why the upload key is unusable (no secret values in it). */
fun uploadSigningProblem(): String {
    val storePath = keystoreProps.getProperty("storeFile")
    return when {
        !keystoreFile.exists() -> "${keystoreFile.path} is missing"
        storePath == null -> "${keystoreFile.name} has no storeFile"
        !file(storePath).exists() -> "the upload keystore named in ${keystoreFile.name} does not exist"
        else -> "the upload key password is unavailable (set COQUINA_KEYSTORE_PASSWORD, or store the DPAPI secret " +
            "named by passwordSecret in ${keystoreFile.name} for this Windows user)"
    }
}
val releaseSigningHelp = "Release builds must be signed with the Coquina upload key and never fall back to the debug key."

android {
    namespace = "digital.bluegrass.coquina"
    // Flutter's default (36). The Kotlin app compiles against 37 with a newer AGP; compileSdk only decides which
    // APIs compile, and targetSdk (behaviour) matches it at 36.
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "digital.bluegrass.coquina"
        // Same as the Kotlin app (Flutter's default would be 24).
        minSdk = 26
        targetSdk = 36
        // From pubspec.yaml `version: <name>+<code>`. The code must stay above the Kotlin app's latest (15 at 0.2.13).
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseRequested && !hasGoogleServices) {
            throw GradleException(
                "Can't build the release: android\\app\\google-services.json is missing (copy it from " +
                    "Claude\\android\\app\\; never run flutterfire configure).",
            )
        }
        // Only resolved (DPAPI shell-out included) when a release build was asked for.
        if (releaseRequested && !ideInjectedSigning) {
            val (storePath, pw) = uploadSigning
                ?: throw GradleException("Can't sign the release: ${uploadSigningProblem()}. $releaseSigningHelp")
            create("upload") {
                storeFile = file(storePath)
                storePassword = pw
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = pw
            }
        }
    }

    buildTypes {
        debug {
            // Installs beside the Play build as "Coquina" with a charcoal icon (src\debug\res), like the Kotlin app.
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
        }
        // The Flutter plugin creates `profile` from `debug` (a one-time initWith in its apply(), before this block),
        // so it would get the debug key but the PLAY id. Play App Signing means no local build can update the Play
        // copy, and on a failed install the Flutter tool uninstalls the app, deleting its data. So profile builds
        // use the .dev id too (registered in Firebase; same key as debug, so they update in place).
        getByName("profile") {
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-profile"
        }
        release {
            // Upload key or nothing: never the debug key (see the guard after this block).
            signingConfig = signingConfigs.findByName("upload")
            // The Kotlin release is not minified; Flutter turns R8 on by default. Off for parity until Phase 6
            // decides (R8 needs keep rules for the plugins and a phone smoke test).
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

// Safety net for release tasks the name check above missed (e.g. run as a dependency): packaging or bundling a
// release without the upload key fails before any work, instead of producing an unsigned / debug-signed artifact.
gradle.taskGraph.whenReady {
    if (ideInjectedSigning || android.signingConfigs.findByName("upload") != null) return@whenReady
    val finalTasks = setOf("packageRelease", "bundleRelease", "signReleaseBundle", "packageReleaseBundle", "packageReleaseUniversalApk")
    val releasePackaging = allTasks.filter { t -> t.project == project && t.name in finalTasks }
    if (releasePackaging.isNotEmpty()) {
        throw GradleException(
            "Can't sign the release (${releasePackaging.first().name}): ask for a release task by name, e.g. " +
                "flutter build appbundle, so the upload key is loaded. ${uploadSigningProblem()}? $releaseSigningHelp",
        )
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

// Phase 6: the app's own native code (NotificationsChannel, TimerAlarmReceiver, MealTrainReminderWorker).
// work-runtime: the version the workmanager plugin already brings (workmanager_android 0.10.9), so no second copy.
// core: NotificationCompat / ContextCompat (the Flutter embedding brings it too; declared because we compile against it).
dependencies {
    implementation("androidx.work:work-runtime:2.11.2")
    implementation("androidx.core:core:1.17.0")
    // Todd's change (1.0.10): Snap a recipe reads text on the phone (bundled Latin model: works offline, no Play services).
    implementation("com.google.mlkit:text-recognition:16.0.1")
    // Todd's change (1.0.22): offline hands-free on phones with no speech recognizer (VoiceChannel.kt). Vosk is
    // Apache-2.0, JNA Apache-2.0/LGPL-2.1; native code is 16 KB page aligned; minSdk 21. The ~40 MB English model is NOT bundled: the app
    // downloads it only when asked (features/cooking/voice_pack.dart).
    implementation("com.alphacephei:vosk-android:0.3.75@aar")
    implementation("net.java.dev.jna:jna:5.18.1@aar")
}
