// milk-scrobbler for macOS: listens to the Music app and sends plays to my own server
// (any ListenBrainz-style API). Runs in the background as a launchd agent.
//
// A play counts once the song has actually played for half its length, or 4 minutes,
// whichever comes first (the same rule as Last.fm). Songs under 30 seconds never count.
// If the server can't be reached, finished plays wait in queue.json and are sent later.

import Foundation

struct Config: Codable {
    var server: String // e.g. https://www.sylk.monster/api/listen
    var token: String
}

let home = FileManager.default.homeDirectoryForCurrentUser
let dir = home.appendingPathComponent("Library/Application Support/MilkScrobbler")
let configURL = dir.appendingPathComponent("config.json")
let queueURL = dir.appendingPathComponent("queue.json")

let stamp = ISO8601DateFormatter()
func log(_ s: String) {
    print("[\(stamp.string(from: Date()))] \(s)")
    fflush(stdout)
}

guard let raw = try? Data(contentsOf: configURL),
      let config = try? JSONDecoder().decode(Config.self, from: raw) else {
    log("No config at \(configURL.path). Run install.sh first.")
    exit(1)
}
let base = config.server.hasSuffix("/") ? String(config.server.dropLast()) : config.server

struct Track: Equatable {
    let id: String
    let name: String
    let artist: String
    let album: String
    let duration: Double // seconds, 0 when unknown

    var metadata: [String: Any] {
        var info: [String: Any] = ["media_player": "Apple Music", "submission_client": "milk-scrobbler-mac"]
        if duration > 0 { info["duration_ms"] = Int(duration * 1000) }
        var m: [String: Any] = ["artist_name": artist, "track_name": name, "additional_info": info]
        if !album.isEmpty { m["release_name"] = album }
        return m
    }
}

final class Scrobbler {
    private var current: Track?
    private var startedAt = Date()
    private var played: Double = 0 // seconds actually playing
    private var resumedAt: Date? // nil while paused
    private var sent = false
    private var queue: [[String: Any]] = []
    private var flushing = false
    private let endpoint: URL?
    private let token: String

    init(server: String, token: String) {
        endpoint = URL(string: server + "/1/submit-listens")
        self.token = token
        if let d = try? Data(contentsOf: queueURL),
           let q = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            queue = q
            if !q.isEmpty { log("\(q.count) plays waiting to be sent") }
        }
    }

    // MARK: Music app events

    func handle(_ info: [AnyHashable: Any]) {
        tick()
        let state = info["Player State"] as? String ?? ""
        switch state {
        case "Playing":
            guard let track = Self.track(from: info) else { return }
            if track != current {
                start(track)
            } else if resumedAt == nil {
                resumedAt = Date()
                nowPlaying(track)
            }
        case "Paused":
            resumedAt = nil
        default: // "Stopped"
            current = nil
            resumedAt = nil
        }
    }

    private static func track(from info: [AnyHashable: Any]) -> Track? {
        let name = (info["Name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let artist = (info["Artist"] as? String ?? info["Album Artist"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !artist.isEmpty else { return nil }
        let ms = (info["Total Time"] as? NSNumber)?.doubleValue ?? 0
        let pid = (info["PersistentID"] as? NSNumber)?.stringValue ?? "\(artist)|\(name)"
        return Track(id: pid, name: name, artist: artist, album: info["Album"] as? String ?? "", duration: ms / 1000)
    }

    private func start(_ track: Track) {
        current = track
        startedAt = Date()
        played = 0
        resumedAt = Date()
        sent = false
        log("playing: \(track.artist) - \(track.name)")
        nowPlaying(track)
    }

    // MARK: Every few seconds

    func tick() {
        let now = Date()
        if let r = resumedAt {
            played += now.timeIntervalSince(r)
            resumedAt = now
        }
        guard let track = current else { return flush() }

        // On repeat, the same song starts over without a new event.
        if sent, track.duration > 0, played > track.duration + 5 {
            log("repeat: \(track.artist) - \(track.name)")
            startedAt = now
            played = 0
            sent = false
        }

        let enough = track.duration > 0 ? min(track.duration / 2, 240) : 240
        if !sent, track.duration == 0 || track.duration >= 30, played >= enough {
            sent = true
            let listen: [String: Any] = ["listened_at": Int(startedAt.timeIntervalSince1970), "track_metadata": track.metadata]
            queue.append(listen)
            saveQueue()
            log("scrobble: \(track.artist) - \(track.name)")
        }
        flush()
    }

    // MARK: Server

    private func nowPlaying(_ track: Track) {
        post(["listen_type": "playing_now", "payload": [["track_metadata": track.metadata]]]) { ok, code in
            if !ok { log("now playing not sent (\(code))") }
        }
    }

    private func flush() {
        guard !queue.isEmpty, !flushing else { return }
        flushing = true
        let batch = Array(queue.prefix(100))
        let type = batch.count == 1 ? "single" : "import"
        post(["listen_type": type, "payload": batch]) { [self] ok, code in
            DispatchQueue.main.async { [self] in
                flushing = false
                if ok || code == 400 {
                    // 400 means the server will never take these: don't retry forever.
                    if code == 400 { log("server refused \(batch.count) plays, dropped") }
                    queue.removeFirst(min(batch.count, queue.count))
                    saveQueue()
                    if ok { log("sent \(batch.count) play\(batch.count == 1 ? "" : "s")") }
                } else if code != lastFailure {
                    lastFailure = code
                    log("server unreachable (\(code)), \(queue.count) waiting")
                }
            }
        }
    }
    private var lastFailure = -2

    private func saveQueue() {
        if let d = try? JSONSerialization.data(withJSONObject: queue) {
            try? d.write(to: queueURL, options: .atomic)
        }
    }

    private func post(_ body: [String: Any], done: @escaping (Bool, Int) -> Void) {
        guard let url = endpoint,
              let data = try? JSONSerialization.data(withJSONObject: body) else { return done(false, -1) }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { _, res, _ in
            let code = (res as? HTTPURLResponse)?.statusCode ?? -1
            done((200..<300).contains(code), code)
        }.resume()
    }
}

let scrobbler = Scrobbler(server: base, token: config.token)
DistributedNotificationCenter.default().addObserver(
    forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main
) { note in
    scrobbler.handle(note.userInfo ?? [:])
}
Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in scrobbler.tick() }
log("milk-scrobbler running, sending to \(base)")
RunLoop.main.run()
