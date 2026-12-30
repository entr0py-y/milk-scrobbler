package monster.sylk.milkscrobbler

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/** Settings, the queue of finished plays, and talking to the server. One per process. */
class Sender private constructor(private val ctx: Context) {
    companion object {
        const val DEFAULT_SERVER = "https://www.sylk.monster/api/listen"
        @Volatile private var instance: Sender? = null
        fun get(ctx: Context) = instance ?: synchronized(this) {
            instance ?: Sender(ctx.applicationContext).also { instance = it }
        }
    }

    private val prefs = ctx.getSharedPreferences("milk", Context.MODE_PRIVATE)
    private val queueFile = File(ctx.filesDir, "queue.json")
    private val io = Executors.newSingleThreadExecutor()
    private var queue: JSONArray = runCatching { JSONArray(queueFile.readText()) }.getOrDefault(JSONArray())
    @Volatile private var flushing = false

    var server: String
        get() = prefs.getString("server", DEFAULT_SERVER) ?: DEFAULT_SERVER
        set(v) = prefs.edit().putString("server", v.trim().trimEnd('/')).apply()
    var token: String
        get() = prefs.getString("token", "") ?: ""
        set(v) = prefs.edit().putString("token", v.trim()).apply()

    /** What the app screen shows. */
    var lastEvent: String
        get() = prefs.getString("last", "Nothing yet") ?: "Nothing yet"
        private set(v) = prefs.edit().putString("last", v).apply()
    val waiting: Int get() = synchronized(this) { queue.length() }

    fun nowPlaying(track: Track) = io.execute {
        val body = JSONObject()
            .put("listen_type", "playing_now")
            .put("payload", JSONArray().put(JSONObject().put("track_metadata", track.metadata())))
        post(body)
    }

    fun scrobble(track: Track, startedAtSec: Long) {
        synchronized(this) {
            queue.put(JSONObject().put("listened_at", startedAtSec).put("track_metadata", track.metadata()))
            save()
        }
        lastEvent = "Counted: ${track.artist} – ${track.name}"
        flush()
    }

    fun flush() = io.execute {
        if (flushing || token.isEmpty()) return@execute
        flushing = true
        try {
            while (true) {
                val batch = synchronized(this) {
                    JSONArray().also { b -> for (i in 0 until minOf(queue.length(), 100)) b.put(queue.get(i)) }
                }
                if (batch.length() == 0) break
                val type = if (batch.length() == 1) "single" else "import"
                val code = post(JSONObject().put("listen_type", type).put("payload", batch))
                if (code !in 200..299 && code != 400) {
                    lastEvent = "Server unreachable ($code), ${waiting} waiting"
                    break
                }
                // 400 means the server will never take these: drop them instead of retrying forever.
                synchronized(this) {
                    val rest = JSONArray()
                    for (i in batch.length() until queue.length()) rest.put(queue.get(i))
                    queue = rest
                    save()
                }
                if (code == 400) lastEvent = "Server refused ${batch.length()} plays"
                else lastEvent = "Sent ${batch.length()} play${if (batch.length() == 1) "" else "s"}"
            }
        } finally {
            flushing = false
        }
    }

    /** Asks the server whether the token works. Runs [done] off the main thread. */
    fun check(done: (String) -> Unit) = io.execute {
        val msg = runCatching {
            val c = URL("$server/1/validate-token").openConnection() as HttpURLConnection
            c.connectTimeout = 10_000; c.readTimeout = 10_000
            c.setRequestProperty("Authorization", "Token $token")
            val code = c.responseCode
            val text = (if (code < 400) c.inputStream else c.errorStream)?.bufferedReader()?.readText() ?: ""
            c.disconnect()
            when {
                code == 200 && JSONObject(text).optBoolean("valid") -> "Connected. Token works."
                code == 200 -> "The server says this token is wrong."
                else -> "Server answered $code. Check the address."
            }
        }.getOrElse { "Can't reach the server: ${it.message}" }
        done(msg)
    }

    private fun save() = queueFile.writeText(queue.toString())

    private fun post(body: JSONObject): Int = runCatching {
        val c = URL("$server/1/submit-listens").openConnection() as HttpURLConnection
        c.requestMethod = "POST"
        c.connectTimeout = 15_000; c.readTimeout = 15_000
        c.doOutput = true
        c.setRequestProperty("Content-Type", "application/json")
        c.setRequestProperty("Authorization", "Token $token")
        c.outputStream.use { it.write(body.toString().toByteArray()) }
        val code = c.responseCode
        c.disconnect()
        code
    }.getOrDefault(-1)
}

data class Track(val name: String, val artist: String, val album: String, val durationMs: Long, val player: String) {
    fun metadata(): JSONObject {
        val info = JSONObject().put("media_player", player).put("submission_client", "milk-scrobbler-android")
        if (durationMs > 0) info.put("duration_ms", durationMs)
        val m = JSONObject().put("artist_name", artist).put("track_name", name).put("additional_info", info)
        if (album.isNotEmpty()) m.put("release_name", album)
        return m
    }
}
