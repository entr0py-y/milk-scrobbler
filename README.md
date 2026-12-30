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

## iPhone

iOS doesn't let apps watch Apple Music in the background, so there is no app here.
