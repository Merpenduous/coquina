package digital.bluegrass.coquina.ui.cooking

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import digital.bluegrass.coquina.MainActivity
import digital.bluegrass.coquina.NotificationsChannel
import digital.bluegrass.coquina.R

/**
 * The native half of the cook timers (Phase 6), ported from the frozen Kotlin app's `ui/cooking/Timers.kt`
 * (TimerManager's alarm + notification code, TimerAlarmReceiver, TimerRinger). The timer rules stay in Dart
 * (lib/features/cooking/timers.dart TimerBook / TimerManager); Dart calls these through [NotificationsChannel].
 *
 * Same channel id ("timers"), name, importance, icon, texts, alarm action, `recipe-timer://<id>` data and request codes
 * as Kotlin, so an alarm the Kotlin app set before the Play update is found, replaced or cancelled by the same id.
 */
object TimerAlarms {
    internal const val EXTRA_ID = "timer_id"
    internal const val EXTRA_LABEL = "timer_label"
    internal const val CHANNEL_ID = "timers"

    /** False when notifications were refused (or turned off): timers then ring in-app only, via [TimerRinger]. */
    fun canNotify(context: Context): Boolean {
        val app = context.applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        return NotificationManagerCompat.from(app).areNotificationsEnabled()
    }

    /** True on Android 13+ while POST_NOTIFICATIONS has not been granted (the runtime prompt can be shown). */
    fun needsNotificationPermission(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context.applicationContext, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED

    /** False on API 31+ when the user has not allowed "Alarms & reminders": alarms may ring late. */
    fun canScheduleExact(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val am = context.getSystemService(AlarmManager::class.java) ?: return false
        return am.canScheduleExactAlarms()
    }

    fun cancelAlarmAndNotification(context: Context, id: String) {
        val app = context.applicationContext
        app.getSystemService(AlarmManager::class.java)?.cancel(alarmIntent(app, id, label = null))
        NotificationManagerCompat.from(app).cancel(id.hashCode())
    }

    fun clearNotification(context: Context, id: String) {
        NotificationManagerCompat.from(context.applicationContext).cancel(id.hashCode())
    }

    /** Sets (or replaces: same request code + data) timer [id]'s alarm. Exact when allowed, otherwise inexact. */
    fun schedule(context: Context, id: String, label: String, endsAt: Long) {
        val app = context.applicationContext
        val am = app.getSystemService(AlarmManager::class.java) ?: return
        val pending = alarmIntent(app, id, label)
        if (canScheduleExact(app)) {
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endsAt, pending)
                return
            } catch (_: SecurityException) {
                // Permission revoked between the check and the call: fall through to inexact.
            }
        }
        am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endsAt, pending)
    }

    internal fun alarmIntent(context: Context, id: String, label: String?): PendingIntent {
        val intent = Intent(context, TimerAlarmReceiver::class.java).apply {
            action = "digital.bluegrass.coquina.TIMER_DONE"
            // Same action + component + data identifies the alarm, so cancel and reschedule find it.
            data = android.net.Uri.parse("recipe-timer://$id")
            putExtra(EXTRA_ID, id)
            if (label != null) putExtra(EXTRA_LABEL, label)
        }
        return PendingIntent.getBroadcast(
            context,
            id.hashCode(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    /** "<label> timer is done / Tap to go back to your recipe." */
    fun notify(context: Context, id: String, label: String) {
        val app = context.applicationContext
        val nm = app.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    app.getString(R.string.timer_channel_name),
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply { description = app.getString(R.string.timer_channel_description) },
            )
        }
        val open = PendingIntent.getActivity(
            app,
            0,
            Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(app, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_timer)
            .setContentTitle("$label timer is done")
            .setContentText("Tap to go back to your recipe.")
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        try {
            NotificationManagerCompat.from(app).notify(id.hashCode(), notification)
        } catch (_: SecurityException) {
            // Notifications were turned off after the check.
        }
    }
}

/**
 * Fires when a timer's alarm goes off. Same class name and package as the Kotlin app's receiver (declared in
 * AndroidManifest.xml), so an alarm set by the Kotlin app before the update still lands here.
 *
 * While the Flutter engine is running, Dart decides (TimerManager.onAlarm: a stale alarm for a timer that got
 * "+5 min" is ignored, then a notification or the in-app ring). With no engine (the app was closed), Dart's timer list
 * is gone, which Kotlin treated as "unknown id, the process was restarted: ring": notify, or ring without notifications.
 */
class TimerAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(TimerAlarms.EXTRA_ID) ?: return
        val label = intent.getStringExtra(TimerAlarms.EXTRA_LABEL)
        val app = context.applicationContext
        if (NotificationsChannel.forwardTimerAlarm(id, label) { ringNatively(app, id, label ?: "Kitchen") }) return
        ringNatively(app, id, label ?: "Kitchen")
    }

    private fun ringNatively(context: Context, id: String, label: String) {
        // Without notifications the alarm would be silent: ring and buzz instead.
        if (!TimerAlarms.canNotify(context)) TimerRinger.ring(context) else TimerAlarms.notify(context, id, label)
    }
}

/**
 * In-app ring for when notifications are not allowed: the default alarm sound (or notification sound) for a few
 * seconds plus a vibration. Needs no runtime permission (VIBRATE is install-time). Kotlin's TimerRinger.
 */
object TimerRinger {
    private const val RING_MS = 8_000L
    private val pattern = longArrayOf(0, 600, 300, 600, 300, 600)

    fun ring(context: Context) {
        val app = context.applicationContext
        runCatching {
            val uri = android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_ALARM)
                ?: android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_NOTIFICATION)
            val tone = android.media.RingtoneManager.getRingtone(app, uri)
            tone?.play()
            if (tone != null) {
                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ runCatching { tone.stop() } }, RING_MS)
            }
        }
        runCatching {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                app.getSystemService(android.os.VibratorManager::class.java)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                app.getSystemService(android.os.Vibrator::class.java)
            }
            vibrator?.vibrate(android.os.VibrationEffect.createWaveform(pattern, -1))
        }
    }
}
