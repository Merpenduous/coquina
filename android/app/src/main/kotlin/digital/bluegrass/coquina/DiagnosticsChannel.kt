package digital.bluegrass.coquina

import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

/**
 * The phone facts the Kotlin app read for Settings > Sign-in details (SignInDiagnostics.readPhoneFacts) and Android's
 * own exit records for "Last crash" (CrashLog.lastBadExit), answered on the channel
 * `digital.bluegrass.coquina/diagnostics` (lib/services/auth/sign_in_diagnostics.dart, lib/services/diagnostics/
 * crash_log.dart). Copied from the frozen Kotlin app; local only, nothing leaves the phone.
 *
 * Phase 4 (part 1) wrote this without a Gradle build (none was allowed): check it compiles at the first device build.
 */
object DiagnosticsChannel {
    const val NAME = "digital.bluegrass.coquina/diagnostics"
    private const val MAX_TRACE_BYTES = 512 * 1024

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "phoneFacts" -> result.success(runCatching { phoneFacts(app) }.getOrNull())
                "lastExits" -> result.success(runCatching { lastExits(app) }.getOrNull())
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun phoneFacts(context: Context): Map<String, Any?> {
        val pm = context.packageManager
        val pkg = context.packageName
        val info: PackageInfo? = runCatching {
            if (Build.VERSION.SDK_INT >= 28) pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
            else pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES)
        }.getOrNull()
        val certs = runCatching {
            val sigs = if (Build.VERSION.SDK_INT >= 28) info?.signingInfo?.apkContentsSigners else info?.signatures
            sigs.orEmpty().map { sig ->
                MessageDigest.getInstance("SHA-1").digest(sig.toByteArray()).joinToString(":") { "%02X".format(it) }
            }
        }.getOrDefault(emptyList())
        val installer = runCatching {
            if (Build.VERSION.SDK_INT >= 30) pm.getInstallSourceInfo(pkg).installingPackageName
            else pm.getInstallerPackageName(pkg)
        }.getOrNull()
        val gms = runCatching { pm.getPackageInfo("com.google.android.gms", 0).versionName }.getOrNull()
        val code = info?.let { if (Build.VERSION.SDK_INT >= 28) it.longVersionCode else it.versionCode.toLong() } ?: 0L
        return mapOf(
            "packageName" to pkg,
            "versionName" to (info?.versionName ?: ""),
            "versionCode" to code,
            "installer" to installer,
            "signingSha1" to certs,
            "playServicesVersion" to gms,
            "android" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "device" to listOf(Build.MANUFACTURER, Build.MODEL).filter { !it.isNullOrBlank() }.distinct().joinToString(" ")
                .ifBlank { "unknown" },
        )
    }

    /** The last 10 exit records (API 30+); the ANR trace text only for ANRs, capped. Dart picks and filters. */
    private fun lastExits(context: Context): Map<String, Any?> {
        val sdk = Build.VERSION.SDK_INT
        if (sdk < 30) return mapOf("sdkInt" to sdk, "exits" to emptyList<Any>())
        val am = context.getSystemService(ActivityManager::class.java) ?: return mapOf("sdkInt" to sdk, "exits" to emptyList<Any>())
        val exits = am.getHistoricalProcessExitReasons(context.packageName, 0, 10).map { info ->
            val trace = if (info.reason == android.app.ApplicationExitInfo.REASON_ANR) {
                runCatching {
                    info.traceInputStream?.use { s ->
                        val bytes = s.readNBytesCompat(MAX_TRACE_BYTES)
                        String(bytes, Charsets.UTF_8)
                    }
                }.getOrNull()
            } else {
                null
            }
            mapOf(
                "reason" to info.reason,
                "timestamp" to info.timestamp,
                "description" to info.description,
                "rss" to info.rss,
                "trace" to trace,
            )
        }
        return mapOf("sdkInt" to sdk, "exits" to exits)
    }

    private fun java.io.InputStream.readNBytesCompat(max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(8192)
        var left = max
        while (left > 0) {
            val n = read(buf, 0, minOf(buf.size, left))
            if (n < 0) break
            out.write(buf, 0, n)
            left -= n
        }
        return out.toByteArray()
    }
}
