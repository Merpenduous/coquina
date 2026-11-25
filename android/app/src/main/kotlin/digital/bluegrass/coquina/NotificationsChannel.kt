package digital.bluegrass.coquina

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import digital.bluegrass.coquina.ui.cooking.TimerAlarms
import digital.bluegrass.coquina.ui.cooking.TimerRinger
import digital.bluegrass.coquina.ui.mealtrain.MealTrainReminders
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Cook-timer alarms, the timer notification, the in-app ring, the POST_NOTIFICATIONS prompt, the two settings links
 * and meal-train reminders (Phase 6). Answered on `digital.bluegrass.coquina/notifications`
 * (lib/features/common/notifications.dart). Dart -> here:
 *   state() -> {canNotify, canScheduleExact, needsPermission}
 *   requestPermission() -> canNotify afterwards (prompts only on Android 13+ while not granted)
 *   scheduleTimer{id,label,endsAt} cancelTimer{id} clearTimerNotification{id} notifyTimer{id,label} ring()
 *   openNotificationSettings() openExactAlarmSettings()
 *   scheduleReminder{id,atMillis,title,text} -> bool, cancelReminder{id}
 * Here -> Dart: timerAlarm{id,label} when an alarm rings while the engine runs (see TimerAlarmReceiver).
 */
object NotificationsChannel {
    const val NAME = "digital.bluegrass.coquina/notifications"
    const val PERMISSION_REQUEST = 4711

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var pendingPermission: MethodChannel.Result? = null

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        val app = activity.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            fun str(key: String): String? = call.argument<String>(key)
            try {
                when (call.method) {
                    "state" -> result.success(state(app))
                    "requestPermission" -> requestPermission(app, result)
                    "scheduleTimer" -> {
                        val endsAt = call.argument<Number>("endsAt")?.toLong()
                        val id = str("id")
                        if (id == null || endsAt == null) result.error("args", "id and endsAt are required", null)
                        else {
                            TimerAlarms.schedule(app, id, str("label") ?: "Kitchen", endsAt)
                            result.success(null)
                        }
                    }
                    "cancelTimer" -> { str("id")?.let { TimerAlarms.cancelAlarmAndNotification(app, it) }; result.success(null) }
                    "clearTimerNotification" -> { str("id")?.let { TimerAlarms.clearNotification(app, it) }; result.success(null) }
                    "notifyTimer" -> { str("id")?.let { TimerAlarms.notify(app, it, str("label") ?: "Kitchen") }; result.success(null) }
                    "ring" -> { TimerRinger.ring(app); result.success(null) }
                    "openNotificationSettings" -> { openNotificationSettings(activity); result.success(null) }
                    "openExactAlarmSettings" -> { openExactAlarmSettings(activity); result.success(null) }
                    "scheduleReminder" -> {
                        val id = str("id")
                        val at = call.argument<Number>("atMillis")?.toLong()
                        val title = str("title")
                        if (id == null || at == null || title == null) result.error("args", "id, atMillis and title are required", null)
                        else result.success(MealTrainReminders.schedule(app, id, at, title, str("text").orEmpty()))
                    }
                    "cancelReminder" -> { str("id")?.let { MealTrainReminders.cancel(app, it) }; result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("failed", e.javaClass.simpleName, null)
            }
        }
    }

    /** MainActivity.cleanUpFlutterEngine: alarms that ring from now on are handled natively. */
    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
        pendingPermission?.success(false)
        pendingPermission = null
    }

    private fun state(context: Context): Map<String, Boolean> = mapOf(
        "canNotify" to TimerAlarms.canNotify(context),
        "canScheduleExact" to TimerAlarms.canScheduleExact(context),
        "needsPermission" to TimerAlarms.needsNotificationPermission(context),
    )

    private fun requestPermission(context: Context, result: MethodChannel.Result) {
        val a = activity
        if (a == null || !TimerAlarms.needsNotificationPermission(context) || pendingPermission != null) {
            result.success(TimerAlarms.canNotify(context))
            return
        }
        pendingPermission = result
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            a.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERMISSION_REQUEST)
        }
    }

    /** From MainActivity.onRequestPermissionsResult. */
    fun onPermissionResult(context: Context, requestCode: Int) {
        if (requestCode != PERMISSION_REQUEST) return
        pendingPermission?.success(TimerAlarms.canNotify(context))
        pendingPermission = null
    }

    /**
     * TimerAlarmReceiver: hands a ringing alarm to Dart when the engine runs. False = no engine (ring natively now).
     * [fallback] runs if Dart turns out not to answer.
     */
    fun forwardTimerAlarm(id: String, label: String?, fallback: () -> Unit): Boolean {
        val ch = channel ?: return false
        Handler(Looper.getMainLooper()).post {
            ch.invokeMethod("timerAlarm", mapOf("id" to id, "label" to label), object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result != true) fallback()
                }
                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = fallback()
                override fun notImplemented() = fallback()
            })
        }
        return true
    }

    /** Kotlin CookingScreen openNotificationSettings: the app's notification settings, or its details page. */
    private fun openNotificationSettings(activity: Activity) {
        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            try {
                activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${activity.packageName}")))
            } catch (_: ActivityNotFoundException) {
            }
        }
    }

    /** Kotlin CookingScreen openExactAlarmSettings: "Alarms & reminders" (Android 12+). */
    private fun openExactAlarmSettings(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:${activity.packageName}"))
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            try {
                activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${activity.packageName}")))
            } catch (_: ActivityNotFoundException) {
            }
        }
    }
}
