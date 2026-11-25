package digital.bluegrass.coquina

import android.app.Activity
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Share / Open with intake (Phase 6): the Kotlin app's MainActivity.onCreate / onNewIntent intake, split so that the
 * DECISIONS live in Dart (lib/features/common/intake.dart, unit-tested: FileIntake.fileUriOf, sharedLink, the join
 * link) and only Android work stays here. Channel `digital.bluegrass.coquina/intake`:
 *   Dart -> here: initial() -> the launch intent's facts once (null after, or when the task was reopened from Recents);
 *                 copy{uri, dir, maxBytes} -> {path, name} | {error: "tooBig" | "failed"} (off the main thread)
 *   here -> Dart: intent{...} for every onNewIntent (singleTask: shares into a running app arrive here)
 * An intent's facts: action, type, text (EXTRA_TEXT), stream (EXTRA_STREAM), data (getData), and the app's own
 * storage roots for the own-file refusal: packageName, ownDirs.
 *
 * The copy is Kotlin's FileIntake.copy: a shared uri's read grant belongs to this activity instance, so the file is
 * copied into the cache before the Import screen reads it (the screen adopts the copy). No persistable grant is taken
 * (Kotlin took none for shared files either; see HANDOVER "Phase 6 (build)" for the Recipe Keeper picker).
 */
object IntakeChannel {
    const val NAME = "digital.bluegrass.coquina/intake"

    private var channel: MethodChannel? = null
    private var initial: Map<String, Any?>? = null
    private val io = Executors.newSingleThreadExecutor()
    private val safeExtension = Regex("[a-z0-9]{1,16}")

    /**
     * MainActivity.onCreate. Kotlin read the launch intent only when savedInstanceState == null and the task was not
     * reopened from Recents (a task started by Share keeps ACTION_SEND as its base intent).
     */
    fun onCreate(activity: Activity, savedInstanceState: android.os.Bundle?) {
        val fromHistory = (activity.intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        initial = if (savedInstanceState == null && !fromHistory) facts(activity, activity.intent) else null
    }

    fun register(engine: FlutterEngine, activity: Activity) {
        val app = activity.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "initial" -> {
                    result.success(initial)
                    initial = null
                }
                "copy" -> {
                    val uri = call.argument<String>("uri")
                    val dir = call.argument<String>("dir")
                    val max = call.argument<Number>("maxBytes")?.toLong() ?: (250L shl 20)
                    if (uri == null || dir == null) {
                        result.error("args", "uri and dir are required", null)
                    } else {
                        val main = Handler(Looper.getMainLooper())
                        io.execute {
                            val answer = runCatching { copy(app, Uri.parse(uri), File(dir), max) }
                                .getOrElse { mapOf("error" to "failed") }
                            main.post { result.success(answer) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    /** MainActivity.onNewIntent. */
    fun onNewIntent(context: Context, intent: Intent) {
        channel?.invokeMethod("intent", facts(context, intent))
    }

    fun facts(context: Context, intent: Intent?): Map<String, Any?>? {
        intent ?: return null
        val own = listOfNotNull(
            runCatching { context.dataDir }.getOrNull(),
            runCatching { context.createDeviceProtectedStorageContext().dataDir }.getOrNull(),
            context.filesDir.parentFile,
        ).mapNotNull { runCatching { it.canonicalPath }.getOrNull() }
        return mapOf(
            "action" to intent.action,
            "type" to intent.type,
            // Another app may put anything in its extras, so reading them never throws.
            "text" to runCatching { intent.getStringExtra(Intent.EXTRA_TEXT) }.getOrNull(),
            "stream" to runCatching { streamExtra(intent) }.getOrNull()?.toString(),
            "data" to intent.dataString,
            "packageName" to context.packageName,
            "ownDirs" to own,
        )
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri

    private fun nameOf(context: Context, uri: Uri): String {
        val shown = if (uri.scheme == ContentResolver.SCHEME_CONTENT) {
            runCatching {
                context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            }.getOrNull()
        } else null
        return (shown ?: uri.lastPathSegment).orEmpty().substringAfterLast('/').take(200)
    }

    /** Kotlin FileIntake.copy (ImportCopy's 250 MB cap). Blocking. */
    private fun copy(context: Context, uri: Uri, dir: File, maxBytes: Long): Map<String, Any?> {
        // Never a document of our own provider (Dart refuses these first; checked again here).
        if (uri.scheme == ContentResolver.SCHEME_CONTENT &&
            uri.authority?.substringAfterLast('@')?.startsWith(context.packageName) == true
        ) return mapOf("error" to "failed")
        if (uri.scheme != ContentResolver.SCHEME_CONTENT && uri.scheme != ContentResolver.SCHEME_FILE) {
            return mapOf("error" to "failed")
        }
        val name = nameOf(context, uri)
        val ext = name.substringAfterLast('.', "").lowercase().takeIf(safeExtension::matches) ?: "bin"
        dir.mkdirs()
        val out = File(dir, "${UUID.randomUUID()}.$ext")
        val input = context.contentResolver.openInputStream(uri) ?: return mapOf("error" to "failed")
        var tooBig = false
        try {
            input.use { ins ->
                out.outputStream().use { os ->
                    val buf = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val n = ins.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > maxBytes) {
                            tooBig = true
                            break
                        }
                        os.write(buf, 0, n)
                    }
                }
            }
        } catch (e: Exception) {
            out.delete()
            return mapOf("error" to "failed")
        }
        if (tooBig) {
            out.delete()
            return mapOf("error" to "tooBig")
        }
        return mapOf("path" to out.absolutePath, "name" to name)
    }
}
