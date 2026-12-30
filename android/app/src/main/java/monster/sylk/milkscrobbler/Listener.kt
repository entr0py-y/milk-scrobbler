package monster.sylk.milkscrobbler

import android.content.ComponentName
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSession
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.service.notification.NotificationListenerService

/** Music apps whose plays count, and the name the site shows for each. */
val PLAYERS = mapOf(
    "com.apple.android.music" to "Apple Music",
    "com.spotify.music" to "Spotify",
    "com.google.android.apps.youtube.music" to "YouTube Music",
    "com.jio.media.jiobeats" to "JioSaavn",
    "com.soundcloud.android" to "SoundCloud",
    "com.amazon.mp3" to "Amazon Music",
    "deezer.android.app" to "Deezer",
)

/**
 * Android only lets an app see other apps' media sessions while it holds notification access,
 * which is why this is a notification listener. It never reads the notifications themselves.
 */
class Listener : NotificationListenerService() {
    private val main = Handler(Looper.getMainLooper())
    private var manager: MediaSessionManager? = null
    private val watching = mutableMapOf<MediaSession.Token, Watch>()
    private val onSessions = MediaSessionManager.OnActiveSessionsChangedListener { attach(it ?: emptyList()) }
    private val ticker = object : Runnable {
        override fun run() {
            watching.values.forEach { it.tick() }
            main.postDelayed(this, 5_000)
        }
    }

    override fun onListenerConnected() {
        val m = getSystemService(MediaSessionManager::class.java)
        val me = ComponentName(this, Listener::class.java)
        manager = m
        m.addOnActiveSessionsChangedListener(onSessions, me, main)
        attach(m.getActiveSessions(me))
        main.removeCallbacks(ticker)
        main.post(ticker)
        Sender.get(this).flush()
    }

    override fun onListenerDisconnected() {
        manager?.removeOnActiveSessionsChangedListener(onSessions)
        watching.values.forEach { it.close() }
        watching.clear()
        main.removeCallbacks(ticker)
    }

    private fun attach(sessions: List<MediaController>) {
        val music = sessions.filter { it.packageName in PLAYERS }.associateBy { it.sessionToken }
        (watching.keys - music.keys).forEach { watching.remove(it)?.close() }
        for ((token, c) in music) if (token !in watching) watching[token] = Watch(c, Sender.get(this))
    }
}

/** Follows one music app: which song, and how long it has really been playing. */
private class Watch(private val c: MediaController, private val sender: Sender) : MediaController.Callback() {
    private val player = PLAYERS[c.packageName] ?: c.packageName
    private var track: Track? = null
    private var startedAt = 0L // wall clock, ms
    private var played = 0L // ms actually playing
    private var resumedAt: Long? = null // elapsedRealtime, null while paused
    private var sent = false

    init {
        c.registerCallback(this, Handler(Looper.getMainLooper()))
        update()
    }

    fun close() {
        tick()
        c.unregisterCallback(this)
    }

    override fun onMetadataChanged(metadata: MediaMetadata?) = update()
    override fun onPlaybackStateChanged(state: PlaybackState?) = update()

    private fun read(m: MediaMetadata?): Track? {
        m ?: return null
        val name = m.getString(MediaMetadata.METADATA_KEY_TITLE)?.trim().orEmpty()
        val artist = (m.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: m.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST))?.trim().orEmpty()
        if (name.isEmpty() || artist.isEmpty()) return null
        val album = m.getString(MediaMetadata.METADATA_KEY_ALBUM)?.trim().orEmpty()
        return Track(name, artist, album, m.getLong(MediaMetadata.METADATA_KEY_DURATION), player)
    }

    private fun update() {
        tick()
        val playing = c.playbackState?.state == PlaybackState.STATE_PLAYING
        val now = SystemClock.elapsedRealtime()
        val t = read(c.metadata)
        val current = track
        if (t != null && (current == null || t.name != current.name || t.artist != current.artist)) {
            track = t
            startedAt = System.currentTimeMillis()
            played = 0
            sent = false
            resumedAt = if (playing) now else null
            if (playing) sender.nowPlaying(t)
        } else {
            // Same song: apps often fill in the length a moment later.
            if (t != null && current != null && t.durationMs > 0 && current.durationMs <= 0) track = t
            if (playing && resumedAt == null && track != null) {
                resumedAt = now
                sender.nowPlaying(track!!)
            } else if (!playing) {
                resumedAt = null
            }
        }
    }

    fun tick() {
        val now = SystemClock.elapsedRealtime()
        resumedAt?.let { played += now - it; resumedAt = now }
        val t = track ?: return

        // On repeat, the same song starts over without new metadata.
        if (sent && t.durationMs > 0 && played > t.durationMs + 5_000) {
            startedAt = System.currentTimeMillis()
            played = 0
            sent = false
        }
        // Half the song or 4 minutes, whichever comes first; never songs under 30 seconds.
        val enough = if (t.durationMs > 0) minOf(t.durationMs / 2, 240_000) else 240_000
        if (!sent && (t.durationMs <= 0 || t.durationMs >= 30_000) && played >= enough) {
            sent = true
            sender.scrobble(t, startedAt / 1000)
        }
    }
}
