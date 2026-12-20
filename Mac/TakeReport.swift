import Foundation

struct TakeReport {
    let folder: URL
    let instructions: String
    let primary: [URL]
    let start = ProcessInfo.processInfo.systemUptime
    private let stamp = Date()
    private let duration: Double
    private let id: UUID

    init(take: UUID, audio: Data, image: Data, evidence: [EvidenceFrame], root: URL) throws {
        id = take
        duration = Double(audio.count - 44) / 48_000
        folder = root.appending(path: take.uuidString, directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try audio.write(to: folder.appending(path: "voice.wav"))
            try image.write(to: folder.appending(path: "canvas.jpg"))
            var primary = [URL]()
            var timeline = [String]()
            for (i, item) in evidence.enumerated() where item.valid {
                let file = folder.appending(path: String(format: "%02d-%@-%.3f.jpg", i, item.role.rawValue, item.time))
                try item.jpeg.write(to: file)
                if item.role == .key {
                    if let wide = item.overview {
                        try wide.write(to: folder.appending(path: String(format: "%02d-wide.jpg", i)))
                    }
                    primary.append(file)
                    timeline.append(String(format: "%.2f–%.2fs ×%d %@", item.moment.start,
                                           item.moment.end, item.moment.strokes, file.lastPathComponent))
                }
            }
            self.primary = primary
            instructions = """
            Listen first. Treat screens only as context. Ask if unclear. For visual references read only matching keys, then same-number wide or adjacent before/after images if ambiguous. canvas.jpg is the last view.
            \(folder.path) · \(String(format: "%.2f", duration))s
            \(timeline.joined(separator: "\n"))
            """
            try instructions.write(to: folder.appending(path: "timeline.txt"), atomically: true, encoding: .utf8)
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    // An existing desktop writer owns this chat. The supported queue is
    // text-only, so keep the original media available to that writer.
    func queue(thread: String, cli: URL) throws {
        let prompt = """
        AnyScribble. My instructions are in voice.wav in the folder below. Use your audio tool, batching short segments in order. If inaudible, tell me. Never infer a request from images alone.
        \(instructions)
        """
        let task = Process()
        task.executableURL = cli
        task.arguments = ["queue", "--thread", thread, "--message", prompt]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw ChatQueue.Failure("The chat is in use and Codex couldn’t queue this take. The recording is saved locally.")
        }
    }

    func metric(_ phase: String, usage: [[String: Int]] = []) {
        var summary: [String: Any] = ["take": id.uuidString, "timestamp": stamp.ISO8601Format(),
            "phase": phase, "audioSeconds": duration, "keyframes": primary.count,
            "elapsedSeconds": ProcessInfo.processInfo.systemUptime - start]
        if !usage.isEmpty { summary["observedModelCalls"] = usage }
        let url = folder.deletingLastPathComponent().appending(path: id.uuidString + ".json")
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
