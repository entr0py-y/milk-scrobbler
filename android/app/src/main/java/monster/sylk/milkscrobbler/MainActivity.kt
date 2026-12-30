package monster.sylk.milkscrobbler

import android.app.Activity
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/** One screen: is it allowed to listen, where plays go, and what happened last. */
class MainActivity : Activity() {
    private lateinit var access: TextView
    private lateinit var allow: Button
    private lateinit var status: TextView
    private lateinit var server: EditText
    private lateinit var token: EditText
    private val sender by lazy { Sender.get(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        takeSetup(intent)

        val pad = dp(24)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, pad * 2, pad, pad)
        }
        col.addView(text("milk-scrobbler", 28f))
        col.addView(text("Sends what you play to sylk.monster/listen.", 15f, top = 4, muted = true))

        access = text("", 16f, top = 32)
        col.addView(access)
        allow = Button(this).apply {
            text = "Allow music access"
            setOnClickListener { startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }
        }
        col.addView(allow)

        col.addView(text("Server", 13f, top = 28, muted = true))
        server = EditText(this).apply {
            setText(sender.server)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        }
        col.addView(server)
        col.addView(text("Token", 13f, top = 12, muted = true))
        token = EditText(this).apply {
            setText(sender.token)
            hint = "LISTEN_TOKEN from the site"
            // Single line first: setting it afterwards would undo the password dots.
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        }
        col.addView(token)
        col.addView(Button(this).apply {
            text = "Save and check"
            setOnClickListener {
                sender.server = server.text.toString()
                sender.token = token.text.toString()
                status.text = "Checking…"
                sender.check { msg -> runOnUiThread { status.text = msg; sender.flush() } }
            }
        })

        status = text("", 15f, top = 28)
        col.addView(status)
        col.addView(text("Counts Apple Music, Spotify, YouTube Music, JioSaavn, SoundCloud, Amazon Music and Deezer. " +
            "A song counts after half of it has played, or 4 minutes.", 13f, top = 24, muted = true))

        setContentView(ScrollView(this).apply { addView(col) })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeSetup(intent)
        server.setText(sender.server)
        token.setText(sender.token)
    }

    override fun onResume() {
        super.onResume()
        val on = hasAccess()
        access.text = if (on) "Music access: on" else "Music access: off. Allow it so plays can be counted."
        allow.visibility = if (on) View.GONE else View.VISIBLE
        val waiting = sender.waiting
        status.text = sender.lastEvent + if (waiting > 0) "\n$waiting play${if (waiting == 1) "" else "s"} waiting to send" else ""
    }

    /** Lets a computer set things up over adb: am start -n …/.MainActivity --es token … --es server … */
    private fun takeSetup(i: Intent?) {
        i?.getStringExtra("server")?.let { sender.server = it }
        i?.getStringExtra("token")?.let { sender.token = it }
        i?.removeExtra("token")
    }

    private fun hasAccess() =
        getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(ComponentName(this, Listener::class.java))

    private fun text(s: String, size: Float, top: Int = 0, muted: Boolean = false) = TextView(this).apply {
        text = s
        setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
        gravity = Gravity.START
        if (muted) alpha = 0.7f
        layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(top) }
    }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
}
