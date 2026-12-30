#!/bin/sh
# Stops the helper and removes it. Plays still waiting in the queue are deleted too.
launchctl bootout "gui/$(id -u)/monster.sylk.milk-scrobbler" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/monster.sylk.milk-heavy-rotation" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/monster.sylk.milk-scrobbler.plist" "$HOME/Library/LaunchAgents/monster.sylk.milk-heavy-rotation.plist"
rm -rf "$HOME/Library/Application Support/MilkScrobbler"
echo "removed"
