package com.example.verve

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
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
        val artwork = call.argument<ByteArray>("artwork")

        val bitmap = artwork?.let { decodeArtwork(it) }
        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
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
            .build()
        mediaSession.setPlaybackState(playbackState)
        mediaSession.isActive = true

        showNotification(
            title = title,
            artist = artist,
            playing = playing,
            position = position,
            duration = duration,
            repeatMode = repeatMode,
            shuffle = shuffle,
            artwork = bitmap,
        )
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

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        notificationManager = manager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Verve playback",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Track controls and playback state"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }

    private fun showNotification(
        title: String,
        artist: String,
        playing: Boolean,
        position: Long,
        duration: Long,
        repeatMode: String,
        shuffle: Boolean,
        artwork: Bitmap?,
    ) {
        requestNotificationPermission()
        if (notificationManager == null) {
            notificationManager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        }
        val mediaSession = session ?: return
        val builder: Notification.Builder = if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
        ) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            val legacy = Notification.Builder(this)
            legacy
        }

        val openPlayer = PendingIntent.getActivity(
            this,
            100,
            Intent(this, MainActivity::class.java)
                .setAction(ACTION_OPEN_PLAYER)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        builder
            .setSmallIcon(R.drawable.ic_stat_verve)
            .setContentTitle(title)
            .setContentText(artist)
            .setContentIntent(openPlayer)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setOngoing(playing)
            .setColor(0xFF8B5CF6.toInt())
            .setStyle(
                Notification.MediaStyle()
                    .setMediaSession(mediaSession.sessionToken)
                    .setShowActionsInCompactView(1, 2, 3),
            )
            .addAction(action(REPEAT_ACTION, R.drawable.ic_media_repeat, "Repeat", 10))
            .addAction(action(PREVIOUS_ACTION, R.drawable.ic_media_previous, "Previous", 11))
            .addAction(
                action(
                    if (playing) PAUSE_ACTION else PLAY_ACTION,
                    if (playing) R.drawable.ic_media_pause else R.drawable.ic_media_play,
                    if (playing) "Pause" else "Play",
                    12,
                ),
            )
            .addAction(action(NEXT_ACTION, R.drawable.ic_media_next, "Next", 13))
            .addAction(action(SHUFFLE_ACTION, R.drawable.ic_media_shuffle, "Shuffle", 14))

        if (artwork != null) builder.setLargeIcon(artwork)

        // Полоса прогресса: на старых версиях Android это единственный
        // способ показать позицию прямо в уведомлении.
        if (duration > 0) {
            builder.setProgress(
                duration.toInt().coerceAtLeast(1),
                position.coerceIn(0, duration).toInt(),
                false,
            )
        }

        // Повтор и случайный порядок отражаются в подписи, потому что
        // стандартных иконок состояния в MediaStyle нет.
        if (repeatMode != "off" || shuffle) {
            val parts = mutableListOf<String>()
            if (repeatMode == "one") parts.add("Repeat one")
            if (repeatMode == "all") parts.add("Repeat all")
            if (shuffle) parts.add("Shuffle")
            builder.setSubText(parts.joinToString(" · "))
        }

        try {
            notificationManager?.notify(NOTIFICATION_ID, builder.build())
        } catch (_: SecurityException) {
            // Нет разрешения на уведомления — медиасессия всё равно жива.
        }
    }

    private fun action(
        actionName: String,
        icon: Int,
        title: String,
        requestCode: Int,
    ): Notification.Action {
        val intent = Intent(this, MediaActionReceiver::class.java).setAction(actionName)
        val pending = PendingIntent.getBroadcast(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Action.Builder(icon, title, pending).build()
    }

    private fun clearMediaSession() {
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
        try {
            session?.release()
        } catch (_: Throwable) {
            // Сессия уже освобождена.
        }
        session = null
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

private const val CHANNEL_ID = "verve_playback"
private const val NOTIFICATION_ID = 7313

private const val ACTION_OPEN_PLAYER = "com.example.verve.OPEN_PLAYER"
private const val PLAY_ACTION = "com.example.verve.MEDIA_PLAY"
private const val PAUSE_ACTION = "com.example.verve.MEDIA_PAUSE"
private const val NEXT_ACTION = "com.example.verve.MEDIA_NEXT"
private const val PREVIOUS_ACTION = "com.example.verve.MEDIA_PREVIOUS"
private const val REPEAT_ACTION = "com.example.verve.MEDIA_REPEAT"
private const val SHUFFLE_ACTION = "com.example.verve.MEDIA_SHUFFLE"
