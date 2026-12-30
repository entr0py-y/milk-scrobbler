#!/usr/bin/env python3
"""Builds the iPhone package: dist/monster.sylk.milk-scrobbler_<version>_iphoneos-arm64.deb

For rootless jailbreaks (palera1n and friends): files go under /var/jb, architecture iphoneos-arm64.
It holds no secrets; the server address and token go in /var/mobile/.milk-scrobbler/config on the phone.
Pure Python, so it builds on a Mac without dpkg.
"""
import gzip
import io
import os
import tarfile
import time

VERSION = "1.0.0"
NAME = "monster.sylk.milk-scrobbler"
HERE = os.path.dirname(os.path.abspath(__file__))
NOW = int(time.time())

PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>monster.sylk.milk-scrobbler</string>
    <key>ProgramArguments</key>
    <array>
        <string>/var/jb/bin/sh</string>
        <string>/var/jb/usr/libexec/milk-scrobbler/phone.sh</string>
    </array>
    <key>UserName</key>
    <string>mobile</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/var/jb/usr/bin:/var/jb/bin:/usr/bin:/bin</string>
        <key>HOME</key>
        <string>/var/mobile</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>30</integer>
    <key>StandardOutPath</key>
    <string>/var/mobile/.milk-scrobbler/log</string>
    <key>StandardErrorPath</key>
    <string>/var/mobile/.milk-scrobbler/log</string>
</dict>
</plist>
"""

CONTROL = f"""Package: {NAME}
Name: milk-scrobbler
Version: {VERSION}
Architecture: iphoneos-arm64
Description: Sends the songs you play to sylk.monster/listen
Maintainer: entr0py-y
Author: entr0py-y
Section: Utilities
Depends: sqlite3, curl
"""

POSTINST = """#!/var/jb/bin/sh
mkdir -p /var/mobile/.milk-scrobbler
chown mobile:mobile /var/mobile/.milk-scrobbler
chmod 700 /var/mobile/.milk-scrobbler
P=/var/jb/Library/LaunchDaemons/monster.sylk.milk-scrobbler.plist
/var/jb/usr/bin/launchctl unload "$P" 2>/dev/null
/var/jb/usr/bin/launchctl load -w "$P" 2>/dev/null || /var/jb/usr/bin/launchctl bootstrap system "$P" 2>/dev/null
exit 0
"""

PRERM = """#!/var/jb/bin/sh
/var/jb/usr/bin/launchctl unload -w /var/jb/Library/LaunchDaemons/monster.sylk.milk-scrobbler.plist 2>/dev/null
exit 0
"""


def tar_gz(entries):
    """entries: (path, bytes or None for a folder, mode). Owned by root:wheel, like a real package."""
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=NOW) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for path, data, mode in entries:
                info = tarfile.TarInfo(path)
                info.mtime, info.uid, info.gid, info.uname, info.gname, info.mode = NOW, 0, 0, "root", "wheel", mode
                if data is None:
                    info.type = tarfile.DIRTYPE
                    tar.addfile(info)
                else:
                    info.size = len(data)
                    tar.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def ar(members):
    """A Debian package is an `ar` archive: debian-binary, control.tar.gz, data.tar.gz, in that order."""
    out = b"!<arch>\n"
    for name, data in members:
        header = f"{name:<16}{NOW:<12}{0:<6}{0:<6}{'100644':<8}{len(data):<10}`\n"
        out += header.encode() + data + (b"\n" if len(data) % 2 else b"")
    return out


def main():
    with open(os.path.join(HERE, "phone.sh"), "rb") as f:
        script = f.read()
    data_entries = [
        ("./", None, 0o755),
        ("./var/", None, 0o755),
        ("./var/jb/", None, 0o755),
        ("./var/jb/usr/", None, 0o755),
        ("./var/jb/usr/libexec/", None, 0o755),
        ("./var/jb/usr/libexec/milk-scrobbler/", None, 0o755),
        ("./var/jb/usr/libexec/milk-scrobbler/phone.sh", script, 0o755),
        ("./var/jb/Library/", None, 0o755),
        ("./var/jb/Library/LaunchDaemons/", None, 0o755),
        ("./var/jb/Library/LaunchDaemons/monster.sylk.milk-scrobbler.plist", PLIST.encode(), 0o644),
    ]
    size_kb = (len(script) + len(PLIST)) // 1024 + 1
    control_entries = [
        ("./", None, 0o755),
        ("./control", (CONTROL + f"Installed-Size: {size_kb}\n").encode(), 0o644),
        ("./postinst", POSTINST.encode(), 0o755),
        ("./prerm", PRERM.encode(), 0o755),
    ]
    deb = ar([
        ("debian-binary", b"2.0\n"),
        ("control.tar.gz", tar_gz(control_entries)),
        ("data.tar.gz", tar_gz(data_entries)),
    ])
    os.makedirs(os.path.join(HERE, "dist"), exist_ok=True)
    path = os.path.join(HERE, "dist", f"{NAME}_{VERSION}_iphoneos-arm64.deb")
    with open(path, "wb") as f:
        f.write(deb)
    print("built", path, f"({len(deb)} bytes)")


if __name__ == "__main__":
    main()
