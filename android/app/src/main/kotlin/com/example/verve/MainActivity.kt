package com.example.verve

import android.Manifest
import android.app.ActivityManager
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.audiofx.Equalizer
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.ln

// Канал связи с Flutter: доступ к музыке на телефоне, эквалайзер и
// системная медиасессия. Эквалайзер системный (сессия 0 — общий выход),
// поэтому он работает и с audioplayers, который не отдаёт наружу id
// аудиосессии.
class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private var equalizer: Equalizer? = null
    private var session: MediaSession? = null
    private var notificationManager: NotificationManager? = null

    // Аудиофокус запрашивается один раз на приложение, а не каждым плеером:
    // иначе во время кроссфейда входящий трек забирал бы фокус у уходящего.
    private var audioManager: AudioManager? = null
    private var focusRequest: AudioFocusRequest? = null
    private var legacyFocusListener: AudioManager.OnAudioFocusChangeListener? = null
    private var hasAudioFocus = false
    private var resumeAfterFocusGain = false

    // Нажатие на уведомление при холодном старте: Flutter забирает запрос,
    // когда главное меню уже готово открыть плеер.
    private var pendingOpenPlayer = false
    private var notificationAsked = false

    private val requestCode = 7311
    private val notificationRequestCode = 7312

    // Опорные частоты совпадают с полосами в настройках приложения.
    private val uiFrequencies = doubleArrayOf(60.0, 250.0, 1000.0, 4000.0, 12000.0)

    companion object {
        private var commands: MethodChannel? = null

        // Дополнительные кнопки системной панели Android 13+. Система берёт
        // их из PlaybackState.customActions, поэтому повтор и перемешивание
        // доступны прямо в шторке, а не только в уведомлении.
        const val ACTION_REPEAT = "com.example.verve.REPEAT"
        const val ACTION_SHUFFLE = "com.example.verve.SHUFFLE"

        // Команды из уведомления приходят в BroadcastReceiver и медиасессию.
        // MethodChannel можно дёргать только из главного потока.
        fun sendCommand(method: String, argument: Any? = null) {
            val channel = commands ?: return
            Handler(Looper.getMainLooper()).post {
                try {
                    channel.invokeMethod(method, argument)
                } catch (_: Throwable) {
                    // Flutter-движок уже мог закрыться.
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (intent?.action == ACTION_OPEN_PLAYER) pendingOpenPlayer = true
        super.onCreate(savedInstanceState)
        createNotificationChannel()
        // Карточка в недавних приложениях: своё имя и фиолетовый цвет вместо
        // стандартной подписи пакета. Иконка — та же, что на рабочем столе.
        try {
            val icon = BitmapFactory.decodeResource(resources, R.mipmap.ic_launcher)
            setTaskDescription(
                ActivityManager.TaskDescription(
                    "Verve",
                    icon,
                    0xFF1A1026.toInt(),
                ),
            )
        } catch (_: Throwable) {
            // Старые прошивки могут не поддерживать описание задачи.
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "verve/audio_fx")
        commands = channel
        channel.setMethodCallHandler { call, result ->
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
                "updateMediaSession" -> {
                    updateMediaSession(call)
                    result.success(null)
                }
                "clearMediaSession" -> {
                    clearMediaSession()
                    result.success(null)
                }
                "moveTaskToBack" -> {
                    moveTaskToBack(true)
                    result.success(true)
                }
                "consumeOpenPlayer" -> {
                    val open = pendingOpenPlayer
                    pendingOpenPlayer = false
                    result.success(open)
                }
                else -> result.notImplemented()
            }
        }
        ensureMediaSession()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == ACTION_OPEN_PLAYER) {
            pendingOpenPlayer = true
            sendCommand("openPlayer")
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
        val mediaGranted = ContextCompat.checkSelfPermission(this, permission) ==
            PackageManager.PERMISSION_GRANTED
        if (mediaGranted) {
            requestNotificationPermission()
            result.success(true)
            return
        }
        // Второй запрос одновременно не нужен: ждём ответа на первый.
        if (pendingPermission != null) {
            result.success(false)
            return
        }
        val permissions = mutableListOf(permission)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            permissions.add(Manifest.permission.POST_NOTIFICATIONS)
            notificationAsked = true
        }
        pendingPermission = result
        ActivityCompat.requestPermissions(this, permissions.toTypedArray(), requestCode)
    }

    // Android 13 требует явного разрешения на уведомления. Просим один раз:
    // без него медиасессия работает, но уведомление не показывается.
    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (notificationAsked) return
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        notificationAsked = true
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            notificationRequestCode,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == notificationRequestCode) return
        if (requestCode != this.requestCode) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermission?.success(granted)
        pendingPermission = null
    }

    // МЕДИАСЕССИЯ
    // Системная панель, экран блокировки и наушники показывают трек и
    // отправляют команды обратно в Dart. Своя сессия нужна потому, что
    // audioplayers не отдаёт наружу сессию ExoPlayer.
    private fun ensureMediaSession() {
        if (session != null) return
        val mediaSession = MediaSession(this, "Verve player")
        mediaSession.setFlags(
            MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS,
        )
        mediaSession.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = sendCommand("mediaPlay")
            override fun onPause() = sendCommand("mediaPause")
            override fun onSkipToNext() = sendCommand("mediaNext")
            override fun onSkipToPrevious() = sendCommand("mediaPrevious")
            override fun onSeekTo(pos: Long) = sendCommand("mediaSeekTo", pos)
            // Android 13+ показывает эти кнопки в шторке, если они описаны
            // в PlaybackState ниже.
            override fun onCustomAction(action: String, extras: Bundle?) {
                when (action) {
                    ACTION_REPEAT -> sendCommand("mediaRepeat")
                    ACTION_SHUFFLE -> sendCommand("mediaShuffle")
                }
            }
        })
        mediaSession.isActive = true
        session = mediaSession
    }

    private fun updateMediaSession(call: MethodCall) {
        ensureMediaSession()
        val mediaSession = session ?: return
        val title = call.argument<String>("title") ?: return
        val artist = call.argument<String>("artist") ?: ""
        val playing = call.argument<Boolean>("playing") ?: false
        val position = (call.argument<Number>("positionMs") ?: 0).toLong()
        val duration = (call.argument<Number>("durationMs") ?: 0).toLong()
        val repeatMode = call.argument<String>("repeatMode") ?: "off"
        val shuffle = call.argument<Boolean>("shuffle") ?: false
        val repeatLabel = call.argument<String>("repeatLabel") ?: "Repeat"
        val shuffleLabel = call.argument<String>("shuffleLabel") ?: "Shuffle"
        val artwork = call.argument<ByteArray>("artwork")

        val bitmap = artwork?.let { decodeArtwork(it) }
        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, artist)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, duration.coerceAtLeast(0))
            .apply {
                if (bitmap != null) {
                    putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bitmap)
                    putBitmap(MediaMetadata.METADATA_KEY_ART, bitmap)
                }
            }
            .build()
        mediaSession.setMetadata(metadata)

        val state = if (playing) {
            PlaybackState.STATE_PLAYING
        } else {
            PlaybackState.STATE_PAUSED
        }
        val actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS
        val playbackState = PlaybackState.Builder()
            .setActions(actions)
            .setState(state, position.coerceAtLeast(0), if (playing) 1f else 0f)
            .addCustomAction(
                PlaybackState.CustomAction.Builder(
                    ACTION_REPEAT,
                    repeatLabel,
                    R.drawable.ic_media_repeat,
                ).build(),
            )
            .addCustomAction(
                PlaybackState.CustomAction.Builder(
                    ACTION_SHUFFLE,
                    shuffleLabel,
                    R.drawable.ic_media_shuffle,
                ).build(),
            )
            .build()
        mediaSession.setPlaybackState(playbackState)
        mediaSession.isActive = true
        syncAudioFocus(playing)

        // Панель собирается из общего состояния: служба сможет обновлять её
        // и после того, как Flutter перестанет присылать кадры.
        MediaNotificationState.token = mediaSession.sessionToken
        MediaNotificationState.title = title
        MediaNotificationState.artist = artist
        MediaNotificationState.playing = playing
        MediaNotificationState.position = position.coerceAtLeast(0)
        MediaNotificationState.duration = duration.coerceAtLeast(0)
        MediaNotificationState.repeatMode = repeatMode
        MediaNotificationState.shuffle = shuffle
        MediaNotificationState.artwork = bitmap
        PlaybackService.sync(this)
    }

    private fun decodeArtwork(bytes: ByteArray): Bitmap? {
        return try {
            val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
            val max = 512
            val width = decoded.width
            val height = decoded.height
            if (width <= max && height <= max) return decoded
            val scale = max.toFloat() / maxOf(width, height).toFloat()
            val scaled = Bitmap.createScaledBitmap(
                decoded,
                (width * scale).toInt().coerceAtLeast(1),
                (height * scale).toInt().coerceAtLeast(1),
                true,
            )
            if (scaled !== decoded) decoded.recycle()
            scaled
        } catch (_: Throwable) {
            null
        }
    }

    // АУДИОФОКУС
    // Оба плеера audioplayers работают в режиме mixWithOthers и сами фокус не
    // просят. Приложение берёт его один раз, когда начинается воспроизведение:
    // так системные звонки и чужие плееры по-прежнему ставят Verve на паузу,
    // но два трека во время кроссфейда не глушат друг друга.
    private fun syncAudioFocus(playing: Boolean) {
        if (playing) {
            requestAudioFocus()
        } else {
            abandonAudioFocus()
        }
    }

    private fun requestAudioFocus() {
        if (hasAudioFocus) return
        val manager = audioManager
            ?: (getSystemService(Context.AUDIO_SERVICE) as AudioManager).also {
                audioManager = it
            }
        val listener = AudioManager.OnAudioFocusChangeListener { change ->
            handleAudioFocusChange(change)
        }
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = focusRequest
                ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build(),
                    )
                    .setOnAudioFocusChangeListener(listener)
                    .build()
                    .also { focusRequest = it }
            manager.requestAudioFocus(request)
        } else {
            legacyFocusListener = listener
            @Suppress("DEPRECATION")
            manager.requestAudioFocus(
                listener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN,
            )
        }
        hasAudioFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonAudioFocus() {
        if (!hasAudioFocus) return
        hasAudioFocus = false
        resumeAfterFocusGain = false
        val manager = audioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { manager.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            legacyFocusListener?.let { manager.abandonAudioFocus(it) }
        }
    }

    private fun handleAudioFocusChange(change: Int) {
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasAudioFocus = true
                // После звонка продолжаем с того же места, если паузу
                // поставил сам фокус, а не пользователь.
                if (resumeAfterFocusGain) {
                    resumeAfterFocusGain = false
                    sendCommand("mediaPlay")
                }
            }

            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasAudioFocus = false
                if (MediaNotificationState.playing) {
                    resumeAfterFocusGain = true
                    sendCommand("mediaPause")
                }
            }

            AudioManager.AUDIOFOCUS_LOSS -> {
                hasAudioFocus = false
                resumeAfterFocusGain = false
                if (MediaNotificationState.playing) sendCommand("mediaPause")
            }
            // AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK: не мешаем уведомлениям,
            // продолжаем играть — громкость приглушает система.
        }
    }

    private fun createNotificationChannel() {
        createPlaybackChannel(this)
        notificationManager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    }

    private fun clearMediaSession() {
        PlaybackService.stop(this)
        notificationManager?.cancel(NOTIFICATION_ID)
        session?.setPlaybackState(
            PlaybackState.Builder()
                .setState(PlaybackState.STATE_NONE, 0, 0f)
                .build(),
        )
        session?.isActive = false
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
        abandonAudioFocus()
        try {
            session?.release()
        } catch (_: Throwable) {
            // Сессия уже освобождена.
        }
        session = null
        PlaybackService.stop(this)
        notificationManager?.cancel(NOTIFICATION_ID)
        if (commands != null) commands = null
        super.onDestroy()
    }
}

// Кнопки уведомления запускают этот приёмник. Он не открывает приложение:
// команда уходит в уже работающий Flutter-движок.
class MediaActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            PLAY_ACTION -> MainActivity.sendCommand("mediaPlay")
            PAUSE_ACTION -> MainActivity.sendCommand("mediaPause")
            NEXT_ACTION -> MainActivity.sendCommand("mediaNext")
            PREVIOUS_ACTION -> MainActivity.sendCommand("mediaPrevious")
            REPEAT_ACTION -> MainActivity.sendCommand("mediaRepeat")
            SHUFFLE_ACTION -> MainActivity.sendCommand("mediaShuffle")
        }
    }
}

internal const val CHANNEL_ID = "verve_playback"
internal const val NOTIFICATION_ID = 7313

internal const val ACTION_OPEN_PLAYER = "com.example.verve.OPEN_PLAYER"
internal const val PLAY_ACTION = "com.example.verve.MEDIA_PLAY"
internal const val PAUSE_ACTION = "com.example.verve.MEDIA_PAUSE"
internal const val NEXT_ACTION = "com.example.verve.MEDIA_NEXT"
internal const val PREVIOUS_ACTION = "com.example.verve.MEDIA_PREVIOUS"
internal const val REPEAT_ACTION = "com.example.verve.MEDIA_REPEAT"
internal const val SHUFFLE_ACTION = "com.example.verve.MEDIA_SHUFFLE"
