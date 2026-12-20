import Foundation

// Run only through BridgeCheck.py with an isolated local test provider.
@main struct QueueCheck {
    static func main() throws {
        let args = CommandLine.arguments
        guard (5...6).contains(args.count), ProcessInfo.processInfo.environment["ANYSCRIBBLE_FIXTURE"] == "1",
              let id = UUID(uuidString: args[1]) else { exit(2) }
        precondition(ChatQueue.threadID("codex://threads/\(id)") == id)
        precondition(ChatQueue.threadID(" \(id)\n") == id)
        precondition(ChatQueue.threadID("codex://threads/new") == nil)
        precondition(ChatQueue.threadID("https://example.com/threads/\(id)") == nil)
        let audio = try Data(contentsOf: URL(filePath: args[2]))
        let image = try Data(contentsOf: URL(filePath: args[3]))
        let take = UUID()
        var received = Data()
        for i in stride(from: 0, to: audio.count, by: AgentSignal.chunk) {
            let payload = audio.subdata(in: i..<min(audio.count, i + AgentSignal.chunk))
            let packet = try JSONEncoder().encode(AgentSignal.audio(take, payload))
            guard case let .audio(key, chunk) = try JSONDecoder().decode(AgentSignal.self, from: packet), key == take
            else { fatalError("Wrong take") }
            received.append(chunk)
        }
        precondition(received == audio)
        var attempts = 0
        var started = 0
        try ChatQueue.run(thread: id, take: take, audio: received, image: image, executable: URL(filePath: args[4]),
                          root: URL(filePath: "reports").absoluteURL, willSubmit: { attempts += 1 }) { queued in
            precondition(attempts == 1)
            precondition(queued == (args.last == "queued"))
            started += 1
        }
        precondition(started == 1 && attempts == 1)
    }
}
