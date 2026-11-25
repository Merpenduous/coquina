package digital.bluegrass.coquina

import android.app.Activity
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Cook mode keeps the screen on (the Kotlin app set `view.keepScreenOn` while CookingScreen was shown). Answered on
 * `digital.bluegrass.coquina/screen` (lib/features/common/platform_actions.dart): `keepOn(true|false)`.
 *
 * Phase 5b wrote this without a Gradle build (none was allowed): check it compiles at the first device build.
 */
object ScreenChannel {
    const val NAME = "digital.bluegrass.coquina/screen"

    fun register(engine: FlutterEngine, activity: Activity) {
        MethodChannel(engine.dartExecutor.binaryMessenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "keepOn" -> {
                    val on = call.arguments as? Boolean ?: false
                    activity.runOnUiThread {
                        if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
