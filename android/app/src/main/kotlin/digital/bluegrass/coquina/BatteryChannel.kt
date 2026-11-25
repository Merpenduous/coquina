package digital.bluegrass.coquina

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Photo backup waits while the battery is low (the Kotlin app's WorkManager job had `setRequiresBatteryNotLow(true)`).
 * Answered on `digital.bluegrass.coquina/battery` (lib/services/photos/photo_battery.dart): `isLow()` -> true / false,
 * or null when the phone does not say.
 *
 * Low = not plugged in and at or under 15 %: WorkManager's own BatteryNotLowTracker threshold (0.15), and, like
 * Android's ACTION_BATTERY_LOW that JobScheduler follows, never while charging. The sticky ACTION_BATTERY_CHANGED
 * broadcast is read without registering a receiver, so nothing stays registered and no permission is needed.
 *
 * Phase 6 prep wrote this without a Gradle build (none was allowed): check it compiles at the first device build.
 * battery_plus was not used: every version needs upower -> dbus ^0.7, which clashes with connectivity_plus' nm -> dbus
 * ^0.8, so pub cannot resolve it.
 */
object BatteryChannel {
    const val NAME = "digital.bluegrass.coquina/battery"
    private const val LOW_THRESHOLD = 0.15f

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "isLow" -> result.success(runCatching { isLow(app) }.getOrNull())
                else -> result.notImplemented()
            }
        }
    }

    /** True = low, false = fine, null = the phone gave no battery state. */
    fun isLow(context: Context): Boolean? {
        val intent: Intent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return null
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
        if (status == BatteryManager.BATTERY_STATUS_UNKNOWN || level < 0 || scale <= 0) return null
        if (plugged != 0) return false
        return level / scale.toFloat() <= LOW_THRESHOLD
    }
}
