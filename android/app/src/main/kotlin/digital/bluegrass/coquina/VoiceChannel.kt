package digital.bluegrass.coquina

import android.Manifest
import android.app.Activity
import android.content.ComponentName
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
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.SpeechService
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Todd's change (1.0.6): hands-free Cook mode ("next step", "step 3", "read step 2"). Dart: features/cooking/voice.dart.
 * The phone's own speech recognizer, on the device where the phone offers that (Android 12+ on-device recognizer;
 * otherwise the default one, asked to prefer offline), and its own text-to-speech. Nothing is sent anywhere by the
 * app.
 *
 * Todd's change (1.0.22): "hands free stopped, the phone couldn't listen" (Pixel 9 on GrapheneOS, no Google speech
 * services). SpeechRecognizer.isOnDeviceRecognitionAvailable only reads the system's config string, so it says yes on a
 * Pixel build even when the service it names is not installed; the on-device recognizer then failed every start and
 * Dart gave up after four tries. Now: the on-device service is used only when it is really installed, one that fails
 * before it is ready is dropped for the default recognizer, a start that never gets ready is reported as "nostart"
 * (Dart then treats the phone as having no recognizer), and the offline engine (Vosk, Apache-2.0, with the voice pack
 * Dart downloads on request) listens for the fixed commands only when the phone has none.
 *
 *   available -> {listen: bool, speak: bool, offline: bool}
 *   requestMic -> bool (RECORD_AUDIO, asked once by the system)
 *   listen{engine: "system"|"offline", model: path, grammar: json} -> [String] (one utterance; the guesses, best
 *     first; [] when nothing was understood). Errors: mic, unavailable, nostart, busy, speech, offline.
 *   stopListening, speak{text} -> null when done, stopSpeaking
 */
object VoiceChannel {
    const val NAME = "digital.bluegrass.coquina/voice"
    const val MIC_REQUEST = 4712

    private var activity: Activity? = null
    private var recognizer: SpeechRecognizer? = null
    private var recognizerOnDevice = false
    private var onDeviceBroken = false
    private var listening: MethodChannel.Result? = null
    private var micResult: MethodChannel.Result? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private val speaking = HashMap<String, MethodChannel.Result>()
    private val main = Handler(Looper.getMainLooper())
    private var nextUtterance = 0

    // Todd's change (1.0.22): the offline engine. The model loads once (a second or two) on a worker thread.
    private val worker = Executors.newSingleThreadExecutor()
    private var voskModel: Model? = null
    private var voskModelPath: String? = null
    private var voskService: SpeechService? = null
    private var voskRecognizer: Recognizer? = null
    private var voskRun = 0

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "available" -> result.success(
                        mapOf("listen" to canListen(activity), "speak" to true, "offline" to offlineSupported()),
                    )
                    "requestMic" -> requestMic(activity, result)
                    "listen" -> if (call.argument<String>("engine") == "offline") {
                        listenOffline(
                            activity,
                            call.argument<String>("model").orEmpty(),
                            call.argument<String>("grammar"),
                            result,
                        )
                    } else {
                        listen(activity, result)
                    }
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
        val model = voskModel
        voskModel = null
        voskModelPath = null
        if (model != null) worker.execute { runCatching { model.close() } }
    }

    /** Todd's change (1.0.22): the on-device service only when it is really installed (see the header). */
    private fun onDeviceUsable(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 31 || onDeviceBroken) return false
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) return false
        val id = context.resources.getIdentifier("config_defaultOnDeviceSpeechRecognitionService", "string", "android")
        if (id == 0) return true
        val name = runCatching { context.getString(id) }.getOrNull() ?: return true
        val component = ComponentName.unflattenFromString(name) ?: return false
        return try {
            context.packageManager.getServiceInfo(component, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun canListen(context: Context): Boolean =
        onDeviceUsable(context) || SpeechRecognizer.isRecognitionAvailable(context)

    /** The Vosk library is in this build and has native code for this phone. */
    private fun offlineSupported(): Boolean = runCatching {
        Class.forName("org.vosk.Model")
        true
    }.getOrDefault(false)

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
        if (onDeviceUsable(context)) {
            recognizerOnDevice = true
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        } else {
            recognizerOnDevice = false
            SpeechRecognizer.createSpeechRecognizer(context)
        }

    private fun dropRecognizer() {
        recognizer?.destroy()
        recognizer = null
    }

    private fun listen(activity: Activity, result: MethodChannel.Result) {
        if (!hasMic(activity)) { result.error("mic", "no microphone permission", null); return }
        if (!canListen(activity)) { result.error("unavailable", "no speech recognizer", null); return }
        stopOffline()
        listening?.success(emptyList<String>())
        listening = result
        val r = recognizer ?: makeRecognizer(activity).also { recognizer = it }
        var ready = false
        r.setRecognitionListener(object : RecognitionListener {
            override fun onResults(results: Bundle?) =
                finish(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.toList() ?: emptyList())
            override fun onError(error: Int) {
                when (error) {
                    // Nothing (understood) was said: Dart listens again.
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> finish(emptyList())
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> {
                        dropRecognizer()
                        fail("mic", error)
                    }
                    // Still busy with the last one (or cancelled under it): try again in a moment.
                    SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> {
                        dropRecognizer()
                        fail("busy", error)
                    }
                    else -> {
                        val onDevice = recognizerOnDevice
                        dropRecognizer()
                        when {
                            // The on-device service can't run here (missing, no language pack): use the default one.
                            !ready && onDevice -> {
                                onDeviceBroken = true
                                fail(if (SpeechRecognizer.isRecognitionAvailable(activity)) "busy" else "nostart", error)
                            }
                            !ready -> fail("nostart", error)
                            else -> fail("speech", error)
                        }
                    }
                }
            }
            override fun onReadyForSpeech(params: Bundle?) { ready = true }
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

    private fun fail(code: String, error: Int) {
        val res = listening
        listening = null
        res?.error(code, "error $error", error)
    }

    private fun finish(guesses: List<String>) {
        val res = listening
        listening = null
        res?.success(guesses)
    }

    /**
     * Todd's change (1.0.22): one utterance with Vosk, limited to [grammar] (a JSON list of the command phrases plus
     * "[unk]"), from the voice pack Dart downloaded to [path]. Gives back [] after 10 s of nothing.
     */
    private fun listenOffline(activity: Activity, path: String, grammar: String?, result: MethodChannel.Result) {
        if (!hasMic(activity)) { result.error("mic", "no microphone permission", null); return }
        if (path.isEmpty()) { result.error("offline", "no voice pack", null); return }
        recognizer?.cancel()
        stopOffline()
        listening?.success(emptyList<String>())
        listening = result
        val run = ++voskRun
        worker.execute {
            try {
                val model = voskModel?.takeIf { voskModelPath == path } ?: Model(path).also {
                    voskModel?.close()
                    voskModel = it
                    voskModelPath = path
                }
                val rec = if (grammar.isNullOrEmpty()) Recognizer(model, 16000f) else Recognizer(model, 16000f, grammar)
                main.post {
                    if (run != voskRun || listening !== result) { rec.close(); return@post }
                    startVosk(rec, run)
                }
            } catch (e: Exception) {
                main.post { if (run == voskRun) fail("offline", -1) }
            }
        }
    }

    private fun startVosk(rec: Recognizer, run: Int) {
        val service = try {
            SpeechService(rec, 16000f)
        } catch (e: Exception) {
            rec.close()
            fail("nostart", -1)
            return
        }
        voskRecognizer = rec
        voskService = service
        fun heard(hypothesis: String?) {
            if (run != voskRun) return
            val text = runCatching { JSONObject(hypothesis ?: "").optString("text") }.getOrDefault("").trim()
            if (text.isEmpty() || text == "[unk]") return
            stopOffline()
            finish(listOf(text.replace("[unk]", "").trim()))
        }
        val started = service.startListening(object : org.vosk.android.RecognitionListener {
            override fun onPartialResult(hypothesis: String?) {}
            override fun onResult(hypothesis: String?) = heard(hypothesis)
            override fun onFinalResult(hypothesis: String?) {
                heard(hypothesis)
                if (run == voskRun) { stopOffline(); finish(emptyList()) }
            }
            override fun onError(exception: Exception?) {
                if (run != voskRun) return
                stopOffline()
                fail("speech", -1)
            }
            override fun onTimeout() {
                if (run != voskRun) return
                stopOffline()
                finish(emptyList())
            }
        }, 10000)
        if (!started) {
            stopOffline()
            fail("busy", -1)
        }
    }

    private fun stopOffline() {
        voskRun++
        val service = voskService
        val rec = voskRecognizer
        voskService = null
        voskRecognizer = null
        if (service != null) {
            runCatching { service.cancel() }
            runCatching { service.shutdown() }
        }
        rec?.let { r -> worker.execute { runCatching { r.close() } } }
    }

    private fun stopListening() {
        recognizer?.cancel()
        stopOffline()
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
