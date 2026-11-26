package digital.bluegrass.coquina

import android.content.Context
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Todd's change (1.0.10): "Snap a recipe". Reads the text in a photo ON THE PHONE with ML Kit's bundled Latin text
 * recognizer (free, offline, nothing leaves the phone). Dart: features/add/snap/ocr.dart.
 *
 *   read{path} -> String (lines joined with \n; "" when there is no text)
 */
object OcrChannel {
    const val NAME = "digital.bluegrass.coquina/ocr"

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("args", "path is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val image = InputImage.fromFilePath(app, Uri.fromFile(File(path)))
                        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                        recognizer.process(image)
                            .addOnSuccessListener { text ->
                                result.success(text.textBlocks.joinToString("\n") { it.text })
                                recognizer.close()
                            }
                            .addOnFailureListener { e ->
                                result.error("ocr", e.javaClass.simpleName, null)
                                recognizer.close()
                            }
                    } catch (e: Exception) {
                        result.error("ocr", e.javaClass.simpleName, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
