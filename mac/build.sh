#!/bin/sh
# Builds the helper for this Mac. Output: ./milk-scrobbler
set -e
cd "$(dirname "$0")"
swiftc -O -swift-version 5 main.swift -o milk-scrobbler
echo "built $(pwd)/milk-scrobbler"
