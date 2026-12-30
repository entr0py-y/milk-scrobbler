#!/usr/bin/env python3
"""Send lifetime play counts from an iPhone's music library to the milk-scrobbler server.

The library (MediaLibrary.sqlitedb) keeps a play count and a last-played date per song,
not a play-by-play history. So this sends lifetime totals (top artists and tracks), plus each
song's last-played time for the recent list. Safe to run again: it replaces the previous import.

  scp the three files from the phone first (see README), then:

  LISTEN_TOKEN=... ./export-library.py /path/to/folder-with-MediaLibrary.sqlitedb
  ./export-library.py /path/to/folder --dry-run      # only show what would be sent

Needs only Python 3.
"""
import argparse
import json
import os
import re
import sqlite3
import ssl
import sys
import time
import unicodedata
import urllib.parse
import urllib.request

# Some Python installs on macOS ship without root certificates; the system's own bundle works.
CTX = ssl.create_default_context()
if os.path.exists("/etc/ssl/cert.pem"):
    CTX.load_verify_locations("/etc/ssl/cert.pem")

APPLE_EPOCH = 978307200  # the library counts seconds from 2001-01-01
TOP_TRACKS = 100
RECENT = 40


def norm(s):
    s = unicodedata.normalize("NFKD", s.lower())
    return re.sub(r"[\W_]+", "", s)


def read_library(folder):
    db = os.path.join(folder, "MediaLibrary.sqlitedb")
    if not os.path.exists(db):
        sys.exit(f"No MediaLibrary.sqlitedb in {folder}")
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    q = lambda sql: con.execute(sql).fetchall()

    total = q("select coalesce(sum(play_count_user),0) from item_stats")[0][0]
    artists = [
        {"name": n.strip(), "plays": int(p)}
        for n, p in q(
            """select a.item_artist, sum(s.play_count_user) p
               from item i join item_stats s on s.item_pid = i.item_pid
               join item_artist a on a.item_artist_pid = i.item_artist_pid
               where s.play_count_user > 0 and trim(a.item_artist) != ''
               group by a.item_artist_pid order by p desc"""
        )
    ]
    tracks = [
        {"artist": a.strip(), "name": t.strip(), "plays": int(p)}
        for t, a, p in q(
            f"""select e.title, a.item_artist, s.play_count_user
                from item i join item_stats s on s.item_pid = i.item_pid
                join item_extra e on e.item_pid = i.item_pid
                join item_artist a on a.item_artist_pid = i.item_artist_pid
                where s.play_count_user > 0 and trim(e.title) != '' and trim(a.item_artist) != ''
                order by s.play_count_user desc limit {TOP_TRACKS}"""
        )
    ]
    recent = [
        {"artist": a.strip(), "name": t.strip(), "album": (al or "").strip(), "playedAt": int(d) + APPLE_EPOCH}
        for t, a, al, d in q(
            f"""select e.title, a.item_artist, al.album, s.date_played
                from item i join item_stats s on s.item_pid = i.item_pid
                join item_extra e on e.item_pid = i.item_pid
                join item_artist a on a.item_artist_pid = i.item_artist_pid
                left join album al on al.album_pid = i.album_pid
                where s.date_played > 0 and trim(e.title) != '' and trim(a.item_artist) != ''
                order by s.date_played desc limit {RECENT}"""
        )
    ]
    return {
        "total": int(total),
        "artists": artists,
        "tracks": tracks,
        "recent": recent,
    }


CACHE = os.path.expanduser("~/.cache/milk-scrobbler/art.json")


def load_cache():
    try:
        with open(CACHE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def find_art(artist, name, country="in"):
    """Cover and Apple Music links from Apple's free search. Only kept when it is really that song."""
    term = urllib.parse.urlencode({"term": f"{artist} {name}"[:200], "entity": "song", "limit": "5", "country": country})
    try:
        with urllib.request.urlopen(f"https://itunes.apple.com/search?{term}", timeout=10, context=CTX) as r:
            results = json.load(r).get("results", [])
    except Exception as e:  # noqa: BLE001 - a missing cover is fine, and worth trying again next time
        print(f"  (couldn't look up {artist} - {name}: {e})")
        return None
    a, n = norm(artist), norm(name)
    for r in results:
        ra, rn = norm(r.get("artistName", "")), norm(r.get("trackName", ""))
        if (ra in a or a in ra) and (rn in n or n in rn):
            img = (r.get("artworkUrl100") or "")
            return {
                "image": re.sub(r"/\d+x\d+bb\.", "/300x300bb.", img) or None,
                "url": (r.get("trackViewUrl") or "").split("?")[0] or None,
                "artistUrl": (r.get("artistViewUrl") or "").split("?")[0] or None,
            }
    return {}  # searched, and Apple doesn't have it: remember that


def with_art(data, wanted):
    """Looks up art for the songs shown on the page (top lists and the newest plays), politely slowly."""
    seen, art, cache = set(), [], load_cache()
    for artist, name in wanted:
        key = f"{norm(artist)}|{norm(name)}"
        if key in seen:
            continue
        seen.add(key)
        if key in cache:  # found before (or known to have no match)
            found = cache[key]
        else:
            print(f"art {len(seen)}: {artist} - {name}")
            found = find_art(artist, name)
            if found is not None:
                cache[key] = found
            time.sleep(3.5)  # Apple allows about 20 searches a minute
        if found:
            art.append({"artist": artist, "name": name, **found})
    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
    with open(CACHE, "w") as f:
        json.dump(cache, f)
    data["art"] = art
    return data


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("folder", help="folder holding MediaLibrary.sqlitedb (and its -wal and -shm files)")
    ap.add_argument("--server", default="https://www.sylk.monster/api/listen")
    ap.add_argument("--dry-run", action="store_true", help="show what would be sent, send nothing")
    ap.add_argument("--no-art", action="store_true", help="skip cover and link lookups")
    args = ap.parse_args()

    data = read_library(args.folder)
    top_artists = data["artists"][:10]
    best = {}  # each top artist's most played song, so their name can link to Apple Music
    for t in data["tracks"]:
        best.setdefault(t["artist"], t)
    wanted = [(t["artist"], t["name"]) for t in data["tracks"][:10]]
    wanted += [(best[a["name"]]["artist"], best[a["name"]]["name"]) for a in top_artists if a["name"] in best]
    wanted += [(r["artist"], r["name"]) for r in data["recent"][:12]]

    print(f"{data['total']:,} plays, {len(data['artists'])} artists, {len(data['tracks'])} top tracks, {len(data['recent'])} recent")
    print("top artists:", ", ".join(f"{a['name']} {a['plays']}" for a in top_artists[:5]))
    if args.dry_run:
        return
    if args.no_art:
        data["art"] = []
    else:
        with_art(data, wanted)

    token = os.environ.get("LISTEN_TOKEN")
    if not token:
        sys.exit("Set LISTEN_TOKEN to the server's token.")
    req = urllib.request.Request(
        args.server.rstrip("/") + "/1/import-library",
        data=json.dumps(data).encode(),
        headers={"Content-Type": "application/json", "Authorization": f"Token {token}"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=60, context=CTX) as r:
            print("server:", r.read().decode())
    except urllib.error.HTTPError as e:
        sys.exit(f"server refused: {e.code} {e.read().decode()}")


if __name__ == "__main__":
    main()
