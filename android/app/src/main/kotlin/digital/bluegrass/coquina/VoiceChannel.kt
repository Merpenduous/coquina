package digital.bluegrass.coquina

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Todd's change (1.0.6): hands-free Cook mode ("next step", "step 3", "read step 2"). Dart: features/cooking/voice.dart.
 * The phone's own speech recognizer, on the device where the phone offers that (Android 12+ on-device recognizer;
 * otherwise the default one, asked to prefer offline), and its own text-to-speech. Nothing is sent anywhere by the
 * app; no package added (the same reasons as NotificationsChannel).
 *
 *   available -> {listen: bool, speak: bool}
 *   requestMic -> bool (RECORD_AUDIO, asked once by the system)
 *   listen -> [String] (one utterance; the recognizer's guesses, best first; [] when nothing was understood)
 *   stopListening, speak{text} -> null when done, stopSpeaking
 */
object VoiceChannel {
    const val NAME = "digital.bluegrass.coquina/voice"
    const val MIC_REQUEST = 4712

    private var activity: Activity? = null
    private var recognizer: SpeechRecognizer? = null
    private var listening: MethodChannel.Result? = null
    private var micResult: MethodChannel.Result? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private val speaking = HashMap<String, MethodChannel.Result>()
    private val main = Handler(Looper.getMainLooper())
    private var nextUtterance = 0

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "available" -> result.success(
                        mapOf("listen" to canListen(activity), "speak" to true),
                    )
                    "requestMic" -> requestMic(activity, result)
                    "listen" -> listen(activity, result)
                    "stopListening" -> { stopListening(); result.success(null) }
                    "speak" -> speak(activity, call.argument<String>("text").orEmpty(), result)
                    "stopSpeaking" -> { stopSpeaking(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("failed", e.javaClass.simpleName, null)
            }
        }
    }

    fun unregister() {
        stopListening()
        recognizer?.destroy()
        recognizer = null
        stopSpeaking()
        tts?.shutdown()
        tts = null
        ttsReady = false
        activity = null
    }

    private fun canListen(context: Context): Boolean =
        (Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) ||
            SpeechRecognizer.isRecognitionAvailable(context)

    private fun hasMic(context: Context) =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun requestMic(activity: Activity, result: MethodChannel.Result) {
        if (hasMic(activity)) { result.success(true); return }
        micResult?.success(false)
        micResult = result
        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), MIC_REQUEST)
    }

    fun onPermissionResult(context: Context, requestCode: Int) {
        if (requestCode != MIC_REQUEST) return
        micResult?.success(hasMic(context))
        micResult = null
    }

    private fun makeRecognizer(context: Context): SpeechRecognizer =
        if (Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        } else {
            SpeechRecognizer.createSpeechRecognizer(context)
        }

    private fun listen(activity: Activity, result: MethodChannel.Result) {
        if (!hasMic(activity)) { result.error("mic", "no microphone permission", null); return }
        if (!canListen(activity)) { result.error("unavailable", "no speech recognizer", null); return }
        listening?.success(emptyList<String>())
        listening = result
        val r = recognizer ?: makeRecognizer(activity).also { recognizer = it }
        r.setRecognitionListener(object : RecognitionListener {
            override fun onResults(results: Bundle?) =
                finish(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.toList() ?: emptyList())
            override fun onError(error: Int) {
                when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> finish(emptyList())
                    else -> {
                        val res = listening
                        listening = null
                        // A busy or broken recognizer is made again next time.
                        recognizer?.destroy()
                        recognizer = null
                        res?.error("speech", "error $error", error)
                    }
                }
            }
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(partialResults: Bundle?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
        }
        r.startListening(intent)
    }

    private fun finish(guesses: List<String>) {
        val res = listening
        listening = null
        res?.success(guesses)
    }

    private fun stopListening() {
        recognizer?.cancel()
        finish(emptyList())
    }

    private fun speak(context: Context, text: String, result: MethodChannel.Result) {
        if (text.isBlank()) { result.success(null); return }
        val id = "u${nextUtterance++}"
        speaking[id] = result
        val engine = tts
        if (engine != null && ttsReady) {
            engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, id)
            return
        }
        if (engine == null) {
            tts = TextToSpeech(context.applicationContext) { status ->
                ttsReady = status == TextToSpeech.SUCCESS
                val t = tts
                if (!ttsReady || t == null) {
                    speaking.values.forEach { it.error("tts", "text-to-speech unavailable", null) }
                    speaking.clear()
                    return@TextToSpeech
                }
                t.language = Locale.getDefault()
                t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) = done(utteranceId)
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) = done(utteranceId)
                    override fun onStop(utteranceId: String?, interrupted: Boolean) = done(utteranceId)
                })
                // Everything asked for while it started: only the last is said.
                speaking.keys.sorted().dropLast(1).forEach { done(it) }
                speaking.keys.lastOrNull()?.let { t.speak(text, TextToSpeech.QUEUE_FLUSH, null, it) }
            }
        }
    }

    private fun done(id: String?) {
        if (id == null) return
        main.post { speaking.remove(id)?.success(null) }
    }

    private fun stopSpeaking() {
        tts?.stop()
        val all = speaking.keys.toList()
        all.forEach { done(it) }
    }
}
