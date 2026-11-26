package digital.bluegrass.coquina

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Before super: the engine (and Dart's first IntakeChannel "initial" call) may start inside super.onCreate.
        IntakeChannel.onCreate(this, savedInstanceState)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DiagnosticsChannel.register(flutterEngine, this)
        ScreenChannel.register(flutterEngine, this)
        BatteryChannel.register(flutterEngine, this)
        NotificationsChannel.register(flutterEngine, this)
        IntakeChannel.register(flutterEngine, this)
        VoiceChannel.register(flutterEngine, this)
        OcrChannel.register(flutterEngine, this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        NotificationsChannel.unregister()
        IntakeChannel.unregister()
        VoiceChannel.unregister()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // singleTask: a Share or invite link into the running app arrives here (Kotlin MainActivity.onNewIntent).
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        IntakeChannel.onNewIntent(this, intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        NotificationsChannel.onPermissionResult(this, requestCode)
        VoiceChannel.onPermissionResult(this, requestCode)
    }
}
