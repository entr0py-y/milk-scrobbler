#!/bin/sh
# Stops the helper and removes it. Plays still waiting in the queue are deleted too.
launchctl bootout "gui/$(id -u)/monster.sylk.milk-scrobbler" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/monster.sylk.milk-scrobbler.plist"
rm -rf "$HOME/Library/Application Support/MilkScrobbler"
echo "removed"
