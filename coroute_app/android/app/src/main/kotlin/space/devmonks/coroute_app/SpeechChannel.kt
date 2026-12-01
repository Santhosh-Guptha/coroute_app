package space.devmonks.coroute_app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Offline speech command recognizer (MethodChannel "coroute/speech").
 *
 * Uses Android's on-device recognizer (`SpeechRecognizer.createOnDeviceSpeechRecognizer` on Android 12+
 * when available, else `SpeechRecognizer.createSpeechRecognizer` with `EXTRA_PREFER_OFFLINE = true`).
 * Audio never leaves CoRoute; recognition runs for at most 4 000 ms after explicit trigger and ducks
 * other audio transiently while the mic is active.
 */
class SpeechChannel(private val app: Context) : MethodChannel.MethodCallHandler {

    var events: MethodChannel? = null

    private val main = Handler(Looper.getMainLooper())
    private val audio: AudioManager? = app.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    private var recognizer: SpeechRecognizer? = null
    private var usingOnDevice = false
    private var listening = false
    private var lastRmsAtMs = 0L
    private var focusRequest: Any? = null
    private var hasFocus = false
    private var sessionGen = 0

    private val speechAttributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            main.post { stopInternal(emitState = true, reason = "audio_focus_lost") }
        }
    }

    private val timeoutRunnable = Runnable {
        if (listening) {
            stopInternal(emitState = true, reason = "timeout")
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> {
                main.post {
                    val onDevice = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        try { SpeechRecognizer.isOnDeviceRecognitionAvailable(app) } catch (_: Exception) { false }
                    val anyAvail = onDevice || try { SpeechRecognizer.isRecognitionAvailable(app) } catch (_: Exception) { false }
                    result.success(
                        mapOf(
                            "available" to anyAvail,
                            "onDevice" to onDevice,
                            "languages" to listOf("en-IN", "hi-IN", "te-IN"),
                        )
                    )
                }
            }
            "startListening" -> {
                val lang = (call.argument<String>("language") ?: "en-IN").trim().ifEmpty { "en-IN" }
                val rawMax = call.argument<Number>("maxMs")?.toLong() ?: MAX_LISTEN_MS
                val maxMs = rawMax.coerceIn(500L, MAX_LISTEN_MS)
                main.post {
                    val started = startInternal(lang, maxMs)
                    result.success(started)
                }
            }
            "stopListening", "cancel" -> {
                main.post {
                    stopInternal(emitState = true, reason = "cancelled")
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun hasRecordPermission(): Boolean =
        ContextCompat.checkSelfPermission(app, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun startInternal(language: String, maxMs: Long): Map<String, Any?> {
        if (!hasRecordPermission()) {
            emitState("error", reason = "NO_PERMISSION")
            return mapOf("ok" to false, "reason" to "NO_PERMISSION")
        }

        stopInternal(emitState = false, reason = "restarted")
        val gen = ++sessionGen

        val onDeviceCapable = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            try { SpeechRecognizer.isOnDeviceRecognitionAvailable(app) } catch (_: Exception) { false }
        val fallbackCapable = try { SpeechRecognizer.isRecognitionAvailable(app) } catch (_: Exception) { false }
        if (!onDeviceCapable && !fallbackCapable) {
            emitState("error", reason = "UNAVAILABLE")
            return mapOf("ok" to false, "reason" to "UNAVAILABLE")
        }

        val sr = try {
            if (onDeviceCapable && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                usingOnDevice = true
                SpeechRecognizer.createOnDeviceSpeechRecognizer(app)
            } else {
                usingOnDevice = false
                SpeechRecognizer.createSpeechRecognizer(app)
            }
        } catch (_: Exception) {
            if (onDeviceCapable && fallbackCapable) {
                try {
                    usingOnDevice = false
                    SpeechRecognizer.createSpeechRecognizer(app)
                } catch (_: Exception) {
                    null
                }
            } else {
                null
            }
        }

        if (sr == null) {
            emitState("error", reason = "INIT_FAILED")
            return mapOf("ok" to false, "reason" to "INIT_FAILED")
        }

        recognizer = sr
        requestTransientDuckFocus()

        sr.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                if (gen != sessionGen) return
                emitState("listening", onDevice = usingOnDevice)
            }

            override fun onBeginningOfSpeech() {}

            override fun onRmsChanged(rmsdB: Float) {
                if (gen != sessionGen || !listening) return
                val now = SystemClock.elapsedRealtime()
                if (now - lastRmsAtMs >= 90L) {
                    lastRmsAtMs = now
                    events?.invokeMethod("speechRms", mapOf("rmsDb" to rmsdB.toDouble()))
                }
            }

            override fun onBufferReceived(buffer: ByteArray?) {}

            override fun onEndOfSpeech() {}

            override fun onError(error: Int) {
                if (gen != sessionGen) return
                val reason = when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH -> "NO_MATCH"
                    SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "TIMEOUT"
                    SpeechRecognizer.ERROR_AUDIO -> "AUDIO"
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "NO_PERMISSION"
                    SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "OFFLINE_UNAVAILABLE"
                    else -> "ERROR_$error"
                }
                teardownRecognizer()
                emitState("error", errorCode = error, reason = reason)
            }

            override fun onResults(results: Bundle?) {
                if (gen != sessionGen) return
                val list = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) ?: arrayListOf()
                val rawScores = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                val confidences = buildConfidences(list.size, rawScores)
                teardownRecognizer()
                events?.invokeMethod(
                    "speechResult",
                    mapOf(
                        "candidates" to list,
                        "confidences" to confidences,
                        "isFinal" to true,
                        "onDevice" to usingOnDevice,
                    )
                )
                emitState("stopped", reason = "done")
            }

            override fun onPartialResults(partialResults: Bundle?) {
                if (gen != sessionGen || !listening) return
                val list = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) ?: return
                if (list.isEmpty()) return
                events?.invokeMethod(
                    "speechResult",
                    mapOf(
                        "candidates" to list,
                        "confidences" to List(list.size) { 0.5 },
                        "isFinal" to false,
                        "onDevice" to usingOnDevice,
                    )
                )
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1200L)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, app.packageName)
        }

        listening = true
        main.removeCallbacks(timeoutRunnable)
        main.postDelayed(timeoutRunnable, maxMs)
        return try {
            sr.startListening(intent)
            mapOf("ok" to true, "onDevice" to usingOnDevice, "language" to language)
        } catch (e: Exception) {
            teardownRecognizer()
            emitState("error", reason = "START_FAILED")
            mapOf("ok" to false, "reason" to "START_FAILED")
        }
    }

    private fun buildConfidences(count: Int, scores: FloatArray?): List<Double> {
        val out = ArrayList<Double>(count)
        for (i in 0 until count) {
            val s = if (scores != null && i < scores.size && scores[i] >= 0f && scores[i] <= 1f) {
                scores[i].toDouble()
            } else {
                (0.85 - i * 0.08).coerceIn(0.2, 0.95)
            }
            out.add(s)
        }
        return out
    }

    private fun stopInternal(emitState: Boolean, reason: String) {
        sessionGen++
        val wasListening = listening || recognizer != null
        teardownRecognizer()
        if (emitState && wasListening) {
            emitState("stopped", reason = reason)
        }
    }

    private fun teardownRecognizer() {
        main.removeCallbacks(timeoutRunnable)
        listening = false
        val sr = recognizer
        recognizer = null
        if (sr != null) {
            try { sr.cancel() } catch (_: Exception) {}
            try { sr.destroy() } catch (_: Exception) {}
        }
        abandonFocus()
    }

    private fun requestTransientDuckFocus() {
        val am = audio ?: return
        if (hasFocus) return
        val res = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(speechAttributes)
                .setWillPauseWhenDucked(false)
                .setOnAudioFocusChangeListener(focusListener, main)
                .build()
            focusRequest = req
            am.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        }
        hasFocus = (res == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
    }

    private fun abandonFocus() {
        val am = audio ?: return
        if (!hasFocus && focusRequest == null) return
        hasFocus = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = focusRequest as? AudioFocusRequest
                focusRequest = null
                if (req != null) am.abandonAudioFocusRequest(req)
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(focusListener)
            }
        } catch (_: Exception) {}
    }

    private fun emitState(state: String, errorCode: Int? = null, reason: String? = null, onDevice: Boolean? = null) {
        val payload = HashMap<String, Any?>()
        payload["state"] = state
        if (errorCode != null) payload["errorCode"] = errorCode
        if (reason != null) payload["reason"] = reason
        if (onDevice != null) payload["onDevice"] = onDevice
        events?.invokeMethod("speechState", payload)
    }

    fun dispose() {
        main.post {
            stopInternal(emitState = false, reason = "dispose")
            events = null
        }
    }

    companion object {
        private const val MAX_LISTEN_MS = 4000L
    }
}
