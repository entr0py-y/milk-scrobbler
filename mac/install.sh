#!/bin/sh
# Installs the helper as a background agent that starts at login.
#   SERVER=https://www.sylk.monster/api/listen TOKEN=... ./install.sh
# TOKEN is the server's LISTEN_TOKEN. Run again to update; an existing config is kept
# unless SERVER and TOKEN are given.
set -e
cd "$(dirname "$0")"
DIR="$HOME/Library/Application Support/MilkScrobbler"
AGENT="$HOME/Library/LaunchAgents/monster.sylk.milk-scrobbler.plist"
LABEL=monster.sylk.milk-scrobbler

./build.sh
mkdir -p "$DIR" "$HOME/Library/Logs"
cp milk-scrobbler "$DIR/milk-scrobbler"

if [ -n "$SERVER" ] && [ -n "$TOKEN" ]; then
  umask 077
  printf '{"server":"%s","token":"%s"}\n' "$SERVER" "$TOKEN" > "$DIR/config.json"
elif [ ! -f "$DIR/config.json" ]; then
  echo "First install needs SERVER and TOKEN." >&2
  exit 1
fi
chmod 600 "$DIR/config.json"

sed -e "s#__BIN__#$DIR/milk-scrobbler#" -e "s#__LOG__#$HOME/Library/Logs/milk-scrobbler.log#" \
  monster.sylk.milk-scrobbler.plist > "$AGENT"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$AGENT"

# Also sends the "Heavy Rotation" playlist to the site every 30 minutes.
cp heavy-rotation.sh "$DIR/heavy-rotation.sh"
HR=monster.sylk.milk-heavy-rotation
HR_AGENT="$HOME/Library/LaunchAgents/$HR.plist"
sed -e "s#__SCRIPT__#$DIR/heavy-rotation.sh#" -e "s#__LOG__#$HOME/Library/Logs/milk-heavy-rotation.log#" \
  "$HR.plist" > "$HR_AGENT"
launchctl bootout "gui/$(id -u)/$HR" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$HR_AGENT"
echo "installed; logs: ~/Library/Logs/milk-scrobbler.log, ~/Library/Logs/milk-heavy-rotation.log"
