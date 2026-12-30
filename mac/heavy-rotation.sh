#!/bin/sh
# Sends the songs in the Music app's "Heavy Rotation" playlist to the site. Run by launchd every
# 30 minutes (see install.sh). Does nothing while Music isn't open, so it never launches the app.
# Set DRY_RUN=1 to print the list instead of sending it.
DIR="$HOME/Library/Application Support/MilkScrobbler"
CONFIG="$DIR/config.json"
PLAYLIST="${PLAYLIST:-Heavy Rotation}"

pgrep -x Music >/dev/null || exit 0

JSON=$(PLAYLIST="$PLAYLIST" osascript -l JavaScript <<'JXA'
ObjC.import("stdlib");
const music = Application("Music");
let songs = [];
try {
  const tracks = music.playlists.byName($.getenv("PLAYLIST")).tracks;
  const names = tracks.name(), artists = tracks.artist(), albums = tracks.album();
  songs = names.map((n, i) => ({ name: n, artist: artists[i], album: albums[i] }));
} catch (e) {}
JSON.stringify({ songs: songs });
JXA
) || exit 1

if [ "$DRY_RUN" = 1 ]; then echo "$JSON"; exit 0; fi

SERVER=$(plutil -extract server raw -o - "$CONFIG" 2>/dev/null) || exit 1
TOKEN=$(plutil -extract token raw -o - "$CONFIG" 2>/dev/null) || exit 1
BODY=$(mktemp) || exit 1
trap 'rm -f "$BODY"' EXIT
printf '%s' "$JSON" > "$BODY"
# The token goes in through curl's stdin so it never shows in the process list.
printf 'header = "Authorization: Token %s"\n' "$TOKEN" | \
  curl -sS -m 60 -K - -H "Content-Type: application/json" --data-binary "@$BODY" "$SERVER/1/heavy-rotation"
echo
