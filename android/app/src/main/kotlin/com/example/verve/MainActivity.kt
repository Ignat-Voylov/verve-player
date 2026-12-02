package com.example.verve

import android.Manifest
import android.content.pm.PackageManager
import android.media.audiofx.Equalizer
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.ln

// Канал связи с Flutter: доступ к музыке на телефоне и эквалайзер.
// Эквалайзер системный (сессия 0 — общий выход), поэтому он работает
// и с audioplayers, который не отдаёт наружу id аудиосессии.
class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private var equalizer: Equalizer? = null

    private val requestCode = 7311

    // Опорные частоты совпадают с полосами в настройках приложения.
    private val uiFrequencies = doubleArrayOf(60.0, 250.0, 1000.0, 4000.0, 12000.0)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "verve/audio_fx")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensureMediaAccess" -> ensureMediaAccess(result)
                    "setEqualizerBands" -> {
                        // Dart присылает числа, которые могут быть int или
                        // double — приводим к double на стороне Android.
                        val bands = call.argument<List<*>>("bands")?.map {
                            (it as? Number)?.toDouble() ?: 0.0
                        }
                        result.success(applyBands(bands))
                    }
                    "releaseEqualizer" -> {
                        releaseEqualizer()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun mediaPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun ensureMediaAccess(result: MethodChannel.Result) {
        val permission = mediaPermission()
        if (ContextCompat.checkSelfPermission(this, permission) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        // Второй запрос одновременно не нужен: ждём ответа на первый.
        if (pendingPermission != null) {
            result.success(false)
            return
        }
        pendingPermission = result
        ActivityCompat.requestPermissions(this, arrayOf(permission), requestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != this.requestCode) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermission?.success(granted)
        pendingPermission = null
    }

    // Раскладываем пять полос приложения по полосам конкретного телефона.
    // Частоты интерполируются в логарифмической шкале — так кривая звучит
    // ровнее, чем при линейной.
    private fun applyBands(values: List<Double>?): Boolean {
        val bands = values ?: return false
        if (bands.size < 2) return false
        return try {
            val eq = equalizer ?: Equalizer(0, 0).also { equalizer = it }
            val range = eq.bandLevelRange
            val count = eq.numberOfBands.toInt()
            var any = false
            for (index in 0 until count) {
                val centerHz = eq.getCenterFreq(index.toShort()) / 1000.0
                val db = interpolate(bands, centerHz)
                if (db != 0.0) any = true
                val millibels = (db * 100).toInt()
                    .coerceIn(range[0].toInt(), range[1].toInt())
                eq.setBandLevel(index.toShort(), millibels.toShort())
            }
            eq.enabled = any
            true
        } catch (_: Throwable) {
            // На части устройств эффект недоступен — не роняем плеер.
            false
        }
    }

    private fun interpolate(bands: List<Double>, frequency: Double): Double {
        if (frequency <= uiFrequencies.first()) return bands.first()
        if (frequency >= uiFrequencies.last()) return bands.last()
        for (i in 0 until uiFrequencies.size - 1) {
            val left = uiFrequencies[i]
            val right = uiFrequencies[i + 1]
            if (frequency <= right) {
                val t = (ln(frequency) - ln(left)) / (ln(right) - ln(left))
                return bands[i] + (bands[i + 1] - bands[i]) * t
            }
        }
        return 0.0
    }

    private fun releaseEqualizer() {
        try {
            equalizer?.release()
        } catch (_: Throwable) {
            // Эффект уже освобождён.
        }
        equalizer = null
    }

    override fun onDestroy() {
        releaseEqualizer()
        super.onDestroy()
    }
}
