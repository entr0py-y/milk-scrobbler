#!/var/jb/bin/sh
# milk-scrobbler for a jailbroken iPhone (rootless, e.g. palera1n).
#
# Watches the Music library. When a song finishes, the library records the time it was played;
# this sends each new one to the server. It sees songs that are in the library, which is how
# most Apple Music listening ends up, and it sends a play when the song ends, not while it plays.
#
# Settings live in /var/mobile/.milk-scrobbler/config:
#     SERVER=https://www.sylk.monster/api/listen
#     TOKEN=...
# Needs: sqlite3, curl.

DIR="${MILK_DIR:-/var/mobile/.milk-scrobbler}"
DB="${MILK_DB:-/var/mobile/Media/iTunes_Control/iTunes/MediaLibrary.sqlitedb}"
EVERY="${MILK_EVERY:-15}"
APPLE_EPOCH=978307200 # the library counts seconds from 2001-01-01
TAB="$(printf '\t')"

log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }

mkdir -p "$DIR"
chmod 700 "$DIR" 2>/dev/null

query() { sqlite3 -readonly -cmd ".timeout 5000" "$DB" "$1"; }

# Wait for the settings and the library: on first boot after installing, either can be missing.
until [ -r "$DIR/config" ] && [ -r "$DB" ]; do sleep 30; done
. "$DIR/config"
[ -n "$SERVER" ] && [ -n "$TOKEN" ] || { log "config needs SERVER and TOKEN"; sleep 300; exit 1; }
SERVER="${SERVER%/}"

# The library stores play times as decimals (seconds, like 820333502.001), so everything here
# works in whole seconds: "last" is the whole second of the newest play already sent.
newest() { query "select cast(coalesce(max(date_played), 0) as integer) from item_stats"; }

# First run: start from the newest play already in the library, so nothing old is sent again
# (the old history is brought in separately with export-library.py).
seed() { newest > "$DIR/last"; log "starting after $(cat "$DIR/last")"; }
[ -f "$DIR/last" ] || seed

log "milk-scrobbler (iphone) sending to $SERVER"
while true; do
  last="$(cat "$DIR/last" 2>/dev/null)"
  # A damaged state file must never mean "send everything again": start over from the newest play.
  case "$last" in ''|*[!0-9]*|0) seed; last="$(cat "$DIR/last")" ;; esac
  # Never send plays older than a week (a restored or re-synced library can rewrite old dates).
  oldest=$(( $(date +%s) - APPLE_EPOCH - 604800 ))
  from=$(( last + 1 )); [ "$from" -lt "$oldest" ] && from=$oldest

  # One line per new play: "<date_played><TAB><listen as JSON>". json_object takes care of quotes.
  rows="$(query "
    select cast(s.date_played as integer) || char(9) || json_object(
      'listened_at', cast(s.date_played as integer) + $APPLE_EPOCH,
      'track_metadata', json_object(
        'artist_name', a.item_artist,
        'track_name', e.title,
        'release_name', coalesce(al.album, ''),
        'additional_info', json_object('duration_ms', cast(e.total_time_ms as integer),
                                       'media_player', 'iPhone', 'submission_client', 'milk-scrobbler-iphone')))
    from item i
      join item_stats s on s.item_pid = i.item_pid
      join item_extra e on e.item_pid = i.item_pid
      join item_artist a on a.item_artist_pid = i.item_artist_pid
      left join album al on al.album_pid = i.album_pid
    where s.date_played >= $from and trim(e.title) != '' and trim(a.item_artist) != ''
    order by s.date_played asc limit 25;")"

  if [ -n "$rows" ]; then
    echo "$rows" | while IFS="$TAB" read -r played json; do
      code="$(printf '{"listen_type":"single","payload":[%s]}' "$json" |
        curl -s -o /dev/null -w '%{http_code}' --max-time 20 -X POST \
          -H "Authorization: Token $TOKEN" -H 'Content-Type: application/json' \
          --data-binary @- "$SERVER/1/submit-listens")"
      case "$code" in
        2??|400) # 400: the server will never take this one, so skip it rather than retry forever
          echo "$played" > "$DIR/last"
          [ "$code" = 400 ] && log "refused: $json" || log "sent: $json" | cut -c1-160 ;;
        *) log "server said $code, will retry"; exit 1 ;; # leave "last" alone and try again soon
      esac
    done
  fi
  sleep "$EVERY"
done
