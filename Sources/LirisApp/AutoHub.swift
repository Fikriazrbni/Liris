import AppKit
import LirisCore

@MainActor
final class AutoHub {
    static let shared = AutoHub()
    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Liris/Bridge")
    let audio = AudioRecognition()
    private var selected: AutoPacket?
    private var lastDiagnosticsFingerprint: Data?
    private var lastDiagnosticsWrite: TimeInterval = 0
    var diagnosticExtras: [String: Any] = [:]
    private(set) var route = "Waiting for the YouTube or YouTube Music extension"

    func poll() -> TrackSnapshot? {
        let now = Date().timeIntervalSince1970
        writeDiagnosticsIfNeeded(now: now)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let packets = files.compactMap { file -> AutoPacket? in
            let ext = file.pathExtension
            guard ext == "json" || ext == "command" else { return nil }
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? now
            if now - modified > 60 {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            guard ext == "json" else { return nil }
            guard let data = try? Data(contentsOf: file), let packet = try? JSONDecoder().decode(AutoPacket.self, from: data) else {
                return nil
            }
            if let receivedAt = packet.receivedAt, now - receivedAt > 60 {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            guard packet.fresh(at: now) else { return nil }
            return packet
        }.sorted {
            if $0.playing != $1.playing { return $0.playing }
            if $0.session == selected?.session { return true }
            if $1.session == selected?.session { return false }
            return ($0.receivedAt ?? 0) > ($1.receivedAt ?? 0)
        }
        audio.setSuppressed(packets.contains { $0.playing })
        if let packet = packets.first(where: { $0.playing }) ?? (audio.snapshot() == nil ? packets.first : nil) {
            selected = packet; route = packet.origin == "youtube" ? "Auto · YouTube (extension)" : "Auto · YouTube Music (extension)"
            let age = max(0, now - (packet.receivedAt ?? now))
            let position = min(packet.duration > 0 ? packet.duration : .greatestFiniteMagnitude, packet.position + (packet.playing && packet.quantized != true ? age : 0))
            return TrackSnapshot(available: true, id: packet.trackID, title: packet.title, artist: packet.artist, album: packet.album,
                position: position, duration: packet.duration, playing: packet.playing, advertisement: packet.advertisement,
                positionSource: packet.quantized == true ? "extension-progress" : "extension", mediaPosition: packet.quantized == true ? nil : position, progressPosition: packet.quantized == true ? position : nil, mediaPlaying: packet.playing, playbackRate: 1)
        }
        selected = nil
        if let snapshot = audio.snapshot() { route = "Auto · system audio (ShazamIO)"; return snapshot }
        route = audio.activity.isEngaged ? audio.progressStatus : "Waiting for music from the YouTube or YouTube Music extension."
        return nil
    }

    private func writeDiagnosticsIfNeeded(now: TimeInterval) {
        var diagnostics = audio.diagnostics
        diagnostics.merge(diagnosticExtras) { _, new in new }
        var stable = diagnostics
        stable.removeValue(forKey: "updatedAt")
        stable.removeValue(forKey: "callbackAge")
        guard let fingerprint = try? JSONSerialization.data(withJSONObject: stable, options: [.sortedKeys]) else { return }
        let changed = fingerprint != lastDiagnosticsFingerprint
        let periodicRefresh = audio.activity.isEngaged && (now - lastDiagnosticsWrite >= 5)
        guard changed || periodicRefresh else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: diagnostics),
              let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let directory = cache.appendingPathComponent("id.local.liris")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent("audio-status.json"), options: .atomic)
        lastDiagnosticsFingerprint = fingerprint
        lastDiagnosticsWrite = now
    }

    func control(track: TrackSnapshot, position: Double?) throws {
        guard var packet = selected, packet.trackID == track.id, packet.fresh(at: Date().timeIntervalSince1970) else {
            throw BridgeError(message: "This player is using audio recognition. Use the controls in your music app.")
        }
        packet.command = position == nil ? "toggle" : "seek"; packet.target = position
        packet.receivedAt = Date().timeIntervalSince1970
        try JSONEncoder().encode(packet).write(to: directory.appendingPathComponent(packet.session + ".command"), options: .atomic)
    }
    func stop() { audio.stop(); selected = nil }
}
