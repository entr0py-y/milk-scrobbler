# milk-scrobbler

My own Last.fm: small apps that notice what I play and send it to sylk.monster,
which shows it on /listen.

A song counts once it has played for half its length, or 4 minutes, whichever is
first. Songs under 30 seconds never count. Plays that can't be sent wait and are
sent later.

## Server

Lives in the portfolio: `app/api/listen` and `lib/listen-store.ts`, stored in Upstash Redis.
It takes the same requests as ListenBrainz, so other ListenBrainz scrobblers work too:

- `POST /api/listen/1/submit-listens` with `Authorization: Token <LISTEN_TOKEN>`
- `GET /api/listen/1/validate-token`
- `GET /api/listen` is what the page reads

## Mac (`mac/`)

A background helper that listens to the Music app's track changes.

    SERVER=https://www.sylk.monster/api/listen TOKEN=... ./install.sh   # first time
    ./install.sh                                                        # update
    ./uninstall.sh

Log: `~/Library/Logs/milk-scrobbler.log`. Waiting plays: `~/Library/Application Support/MilkScrobbler/queue.json`.

## Android (`android/`)

Reads the playing song from music apps (Apple Music, Spotify, YouTube Music, and a few more)
through notification access. Build with `./gradlew assembleDebug`, then:

    adb install -r app/build/outputs/apk/debug/app-debug.apk
    adb shell cmd notification allow_listener monster.sylk.milkscrobbler/monster.sylk.milkscrobbler.Listener
    adb shell am start -n monster.sylk.milkscrobbler/.MainActivity --es token ...

## iPhone (jailbroken, rootless such as palera1n)

Without a jailbreak, iOS doesn't let any app watch Apple Music in the background. With one, the
phone's music library records every finished play, so `iphone/phone.sh` just watches it.

    python3 iphone/build-deb.py     # makes iphone/dist/...deb (no secrets inside)

1. On the phone, install `sqlite3` from Sileo or Zebra (`curl` is also needed).
2. Put the settings on the phone, over ssh as `mobile`:
   `/var/mobile/.milk-scrobbler/config` with `SERVER=https://www.sylk.monster/api/listen` and `TOKEN=...`
3. Copy the .deb to the phone and install it with Filza or Sileo. It runs as a background daemon.

A play is sent when the song finishes (not while it plays), with its real finish time. It sees
songs in the library; Apple Music songs streamed without adding them aren't in the library.
It never sends plays older than a week, and never replays the library: on first run it starts after the newest play.

### Bringing in the history from before

The library keeps a play count and last-played time per song, not a timeline. So the old history comes
in as lifetime totals (top artists and tracks), plus the last-played times for the recent list:

    scp mobile@PHONE:/var/mobile/Media/iTunes_Control/iTunes/MediaLibrary.sqlitedb* some-folder/
    LISTEN_TOKEN=... python3 iphone/export-library.py some-folder
    python3 iphone/export-library.py some-folder --dry-run    # just look

Safe to repeat: each run replaces the last import and never touches plays scrobbled live.
