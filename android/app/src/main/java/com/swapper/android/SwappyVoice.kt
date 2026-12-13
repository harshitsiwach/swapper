package com.swapper.android

import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay

@Composable
internal fun VoiceButton(enabled: Boolean, open: () -> Unit) {
    IconButton(onClick = open, enabled = enabled, modifier = Modifier.size(44.dp).sticker(Pink, 22, 2)
        .semantics { contentDescription = "Voice input" }) {
        Canvas(Modifier.size(26.dp)) {
            val u = size.width / 26
            drawLine(Ink, Offset(13*u, 5*u), Offset(13*u, 12*u), 8*u, StrokeCap.Round)
            drawArc(Ink, 0f, 180f, false, Offset(5*u, 4*u), androidx.compose.ui.geometry.Size(16*u, 16*u),
                style = androidx.compose.ui.graphics.drawscope.Stroke(2*u, cap = StrokeCap.Round))
            drawLine(Ink, Offset(13*u, 20*u), Offset(13*u, 24*u), 2*u)
            drawLine(Ink, Offset(9*u, 24*u), Offset(17*u, 24*u), 2*u, StrokeCap.Round)
        }
    }
}

private class LocalSpeech(private val context: Context) {
    val supported = Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
    var transcript by mutableStateOf("")
    var error by mutableStateOf<String?>(null)
    var listening by mutableStateOf(false)
    var finishing by mutableStateOf(false)
    private var recognizer: SpeechRecognizer? = null

    fun cancel() {
        val active = recognizer
        recognizer = null
        listening = false
        finishing = false
        active?.cancel()
        active?.destroy()
    }

    fun finish() {
        finishing = true
        recognizer?.stopListening()
    }

    fun start() {
        if (Build.VERSION.SDK_INT < 31 || !supported || listening) return
        transcript = ""
        error = null
        try {
            // EXTRA_PREFER_OFFLINE alone can be ignored. Never create the default recognizer.
            val engine = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            recognizer = engine
            listening = true
            engine.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) = Unit
                override fun onBeginningOfSpeech() = Unit
                override fun onRmsChanged(rmsdB: Float) = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEvent(eventType: Int, params: Bundle?) = Unit
                override fun onEndOfSpeech() { if (recognizer === engine) finishing = true }
                override fun onPartialResults(partialResults: Bundle?) {
                    if (recognizer === engine) transcript = words(partialResults)
                }
                override fun onResults(results: Bundle?) {
                    if (recognizer !== engine) return
                    transcript = words(results)
                    if (transcript.isEmpty()) error = "No words detected. Please try again."
                    cancel()
                }
                override fun onError(code: Int) {
                    if (recognizer !== engine) return
                    error = "Couldn't transcribe locally. Check English speech support or type instead."
                    transcript = ""
                    cancel()
                }
                private fun words(data: Bundle?) = data?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull()?.trim().orEmpty()
            })
            engine.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "en-US")
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            })
        } catch (_: RuntimeException) {
            cancel()
            error = "On-device speech couldn't start. You can still type."
        }
    }
}

@Composable
internal fun VoicePanel(replacing: Boolean, use: (String) -> Unit, close: () -> Unit) {
    val context = LocalContext.current
    val voice = remember(context) { LocalSpeech(context) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (!allowed) voice.error = "Allow microphone access in Settings or type your request."
        else if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) voice.start()
    }
    DisposableEffect(voice) { onDispose { voice.cancel() } }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) {
        if (voice.listening) {
            voice.cancel()
            voice.transcript = ""
            voice.error = "Listening stopped when you left the app."
        }
    }
    LaunchedEffect(voice.listening) {
        if (voice.listening) {
            delay(25_000)
            voice.cancel()
            voice.transcript = ""
            voice.error = "Listening timed out. Try a shorter request."
        }
    }
    ReplyHeading(when {
        voice.finishing -> "Finishing..."
        voice.listening -> "Listening..."
        voice.transcript.isNotEmpty() -> "Check my notes"
        else -> "Voice input"
    }, "English · On device", if (voice.listening) R.drawable.swappythink else R.drawable.swappyhello)
    if (!voice.supported) {
        Text("On-device speech isn't available here. Use the keyboard instead. No cloud transcription is used.")
        Action("Back to typing", Aqua, onClick = close)
        return
    }
    if (voice.listening) {
        val wave by rememberInfiniteTransition(label = "Listening").animateFloat(0f, 1f,
            infiniteRepeatable(tween(650), RepeatMode.Reverse), label = "Pulse")
        Canvas(Modifier.fillMaxWidth().height(32.dp)) {
            for (i in 0..10) {
                val x = center.x + (i - 5) * 13.dp.toPx()
                val h = (4 + (if (i % 2 == 0) wave else 1 - wave) * 10).dp.toPx()
                drawLine(Ink, Offset(x, center.y - h), Offset(x, center.y + h), 6.dp.toPx(), StrokeCap.Round)
            }
        }
    }
    Text("Say a question or swap. Check the amount, token symbols and networks before submitting. Never dictate wallet secrets.")
    if (voice.transcript.isNotEmpty()) Text(voice.transcript, Modifier.fillMaxWidth().sticker(Color.White).padding(16.dp))
    voice.error?.let { Text(it, color = Red) }
    if (voice.listening) Action("Stop listening", Pink, enabled = !voice.finishing, onClick = voice::finish)
    else {
        if (voice.transcript.isNotEmpty()) Action(if (replacing) "Replace request" else "Use transcript", Aqua) {
            use(voice.transcript)
        }
        Action(if (voice.transcript.isEmpty()) "Start listening" else "Record again") {
            permission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }
    TextButton(onClick = { voice.cancel(); close() }, modifier = Modifier.fillMaxWidth()) { Title("Cancel", 17) }
}
