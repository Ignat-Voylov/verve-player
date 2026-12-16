package com.example.verve

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.media.session.MediaSession
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.content.ContextCompat

// Всё, из чего собирается системная панель. Активность обновляет эти поля
// при каждом изменении трека, а служба перерисовывает уведомление и держит
// процесс живым, даже когда экран погашен и Flutter не рисует кадры.
internal object MediaNotificationState {
    var token: MediaSession.Token? = null
    var title: String = ""
    var artist: String = ""
    var playing: Boolean = false
    var position: Long = 0
    var duration: Long = 0
    var repeatMode: String = "off"
    var shuffle: Boolean = false
    var artwork: Bitmap? = null

    fun reset() {
        token = null
        title = ""
        artist = ""
        playing = false
        position = 0
        duration = 0
        repeatMode = "off"
        shuffle = false
        artwork = null
    }
}

// Канал уведомления один на всё приложение: его создают и активность,
// и служба — повторный вызов безопасен.
internal fun createPlaybackChannel(context: Context) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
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

private fun mediaAction(
    context: Context,
    actionName: String,
    icon: Int,
    title: String,
    requestCode: Int,
): Notification.Action {
    val intent = Intent(context, MediaActionReceiver::class.java).setAction(actionName)
    val pending = PendingIntent.getBroadcast(
        context,
        requestCode,
        intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )
    return Notification.Action.Builder(icon, title, pending).build()
}

// Собирает панель из общего состояния. Возвращает null, пока медиасессия
// ещё не готова: тогда показывать нечего.
internal fun buildPlaybackNotification(context: Context): Notification? {
    val token = MediaNotificationState.token ?: return null
    val builder: Notification.Builder = if (
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
    ) {
        Notification.Builder(context, CHANNEL_ID)
    } else {
        @Suppress("DEPRECATION")
        Notification.Builder(context)
    }

    val openPlayer = PendingIntent.getActivity(
        context,
        100,
        Intent(context, MainActivity::class.java)
            .setAction(ACTION_OPEN_PLAYER)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    val title = MediaNotificationState.title
    val artist = MediaNotificationState.artist
    val playing = MediaNotificationState.playing
    val position = MediaNotificationState.position
    val duration = MediaNotificationState.duration

    builder
        .setSmallIcon(R.drawable.ic_stat_verve)
        .setContentTitle(title)
        .setContentText(artist)
        .setContentIntent(openPlayer)
        .setCategory(Notification.CATEGORY_TRANSPORT)
        .setVisibility(Notification.VISIBILITY_PUBLIC)
        .setShowWhen(false)
        .setOnlyAlertOnce(true)
        // Панель остаётся на месте и на паузе: по ней видно, что играло,
        // и её можно вернуть одним нажатием.
        .setOngoing(true)
        .setColor(0xFF8B5CF6.toInt())
        .setStyle(
            Notification.MediaStyle()
                .setMediaSession(token)
                .setShowActionsInCompactView(1, 2, 3),
        )
        .addAction(
            mediaAction(context, REPEAT_ACTION, R.drawable.ic_media_repeat, "Repeat", 10),
        )
        .addAction(
            mediaAction(context, PREVIOUS_ACTION, R.drawable.ic_media_previous, "Previous", 11),
        )
        .addAction(
            mediaAction(
                context,
                if (playing) PAUSE_ACTION else PLAY_ACTION,
                if (playing) R.drawable.ic_media_pause else R.drawable.ic_media_play,
                if (playing) "Pause" else "Play",
                12,
            ),
        )
        .addAction(
            mediaAction(context, NEXT_ACTION, R.drawable.ic_media_next, "Next", 13),
        )
        .addAction(
            mediaAction(context, SHUFFLE_ACTION, R.drawable.ic_media_shuffle, "Shuffle", 14),
        )

    MediaNotificationState.artwork?.let { builder.setLargeIcon(it) }

    // Полоса прогресса: на старых версиях Android это единственный способ
    // показать позицию прямо в уведомлении.
    if (duration > 0) {
        builder.setProgress(
            duration.toInt().coerceAtLeast(1),
            position.coerceIn(0, duration).toInt(),
            false,
        )
    }

    // Повтор и случайный порядок отражаются в подписи, потому что
    // стандартных иконок состояния в MediaStyle нет.
    val repeatMode = MediaNotificationState.repeatMode
    val shuffle = MediaNotificationState.shuffle
    if (repeatMode != "off" || shuffle) {
        val parts = mutableListOf<String>()
        if (repeatMode == "one") parts.add("Repeat one")
        if (repeatMode == "all") parts.add("Repeat all")
        if (shuffle) parts.add("Shuffle")
        builder.setSubText(parts.joinToString(" · "))
    }

    return builder.build()
}

// Передняя служба воспроизведения. Её задача — не декодировать звук (этим
// занимается Flutter), а удерживать процесс и уведомление живыми, пока
// экран выключен или приложение свёрнуто. Пока играет музыка, служба ещё
// и держит частичный wake lock, иначе телефон засыпает через минуту и
// аудио останавливается.
class PlaybackService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var holdingPlayback = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        createPlaybackChannel(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildPlaybackNotification(this)
        if (notification == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            running = true
        } catch (_: Throwable) {
            // Android 12+ может запретить старт из фона. Уведомление всё
            // равно покажем, а служба просто не поднимется.
            return START_NOT_STICKY
        }
        setPlaying(MediaNotificationState.playing)
        return START_STICKY
    }

    // Служба уже работает: обновляем панель напрямую, без повторного
    // startForegroundService — так дешевле и не упирается в ограничения фона.
    fun refresh() {
        val notification = buildPlaybackNotification(this) ?: return
        try {
            notificationManager().notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // Нет разрешения на уведомления — музыка продолжает играть.
        }
        setPlaying(MediaNotificationState.playing)
    }

    fun setPlaying(value: Boolean) {
        if (value == holdingPlayback) return
        holdingPlayback = value
        if (value) acquireWakeLock() else releaseWakeLock()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = power
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "verve:playback")
            .apply {
                setReferenceCounted(false)
                try {
                    acquire()
                } catch (_: Throwable) {
                    // Нет разрешения WAKE_LOCK — работаем без блокировки.
                }
            }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Throwable) {
            // Уже освобождён.
        }
        wakeLock = null
    }

    private fun notificationManager(): NotificationManager =
        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    override fun onDestroy() {
        running = false
        instance = null
        releaseWakeLock()
        try {
            notificationManager().cancel(NOTIFICATION_ID)
        } catch (_: Throwable) {
            // Менеджер уже недоступен.
        }
        super.onDestroy()
    }

    companion object {
        @Volatile
        var running = false
            private set

        private var instance: PlaybackService? = null

        // Вызывается из активности после каждого обновления медиасессии.
        fun sync(context: Context) {
            if (MediaNotificationState.token == null) return
            val active = instance
            if (running && active != null) {
                active.refresh()
                return
            }
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, PlaybackService::class.java),
                )
            } catch (_: Throwable) {
                // Фон запрещён — хотя бы обновим уведомление без службы.
                val notification = buildPlaybackNotification(context) ?: return
                try {
                    (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                        .notify(NOTIFICATION_ID, notification)
                } catch (_: SecurityException) {
                    // Уведомления запрещены.
                }
            }
        }

        fun stop(context: Context) {
            MediaNotificationState.reset()
            try {
                instance?.stopSelf()
            } catch (_: Throwable) {
                // Служба уже остановлена.
            }
            try {
                context.stopService(Intent(context, PlaybackService::class.java))
            } catch (_: Throwable) {
                // Нечего останавливать.
            }
        }
    }
}
