import Foundation

enum ChatQueue {
    static func threadID(_ input: String) -> UUID? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text) { return id }
        guard let url = URL(string: text), url.scheme == "codex", url.host == "threads",
              url.pathComponents.count == 2 else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static var executable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appending(path: ".local/bin/codex"),
                URL(filePath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"),
                URL(filePath: "/opt/homebrew/bin/codex"), URL(filePath: "/usr/local/bin/codex")]
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    static func session(_ id: UUID, title: String = "", project: String = "") -> AgentSession {
        let name = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return AgentSession(id: id.uuidString.lowercased(), provider: "Codex",
                            title: name.isEmpty ? "Untitled chat" : String(name.prefix(96)),
                            project: String(project.prefix(60)))
    }

    static func recentSessions(executable: URL) throws -> [AgentSession] {
        let rpc = try AppServer(executable, timeoutSeconds: 10)
        defer { rpc.close() }
        let response = try rpc.call("thread/list", ["sortKey": "updated_at", "sortDirection": "desc",
                                                     "archived": false, "limit": 20])
        guard let rows = response["data"] as? [Object] else { throw Failure("Couldn't read recent chats.") }
        return sessionRows(rows)
    }

    static func sessionRows(_ rows: [Object]) -> [AgentSession] {
        var seen = Set<UUID>()
        return rows.compactMap { row in
            guard let key = row["id"] as? String, let id = UUID(uuidString: key),
                  row["ephemeral"] as? Bool != true, row["parentThreadId"] as? String == nil,
                  row["canAcceptDirectInput"] as? Bool != false, seen.insert(id).inserted else { return nil }
            let project = ((row["cwd"] as? String ?? "") as NSString).lastPathComponent
            return session(id, title: row["name"] as? String ?? "", project: project)
        }
    }

    static func run(thread: UUID, take: UUID, audio: Data, image: Data, executable: URL,
                    evidence: [EvidenceFrame] = [],
                    root: URL = URL.applicationSupportDirectory.appending(path: "AnyScribble/Takes"),
                    willSubmit: () -> Void = {}, started: (Bool) -> Void) throws {
        guard audio.count > 44, audio.count <= AgentSignal.maxAudio,
              audio.starts(with: Data("RIFF".utf8)), audio[8..<12] == Data("WAVE".utf8),
              image.starts(with: [0xff,0xd8,0xff]), image.count <= 6_000_000 else {
            throw Failure("Invalid audio or frame. Check the local recording.")
        }
        let report = try TakeReport(take: take, audio: audio, image: image, evidence: evidence, root: root)
        var queued = false
        var phase = "failed"
        var usages = [[String: Int]]()
        defer {
            report.metric(phase, usage: usages)
            if !queued { try? FileManager.default.removeItem(at: report.folder) }
        }
        let voice = report.folder.appending(path: "voice.wav")
        let frame = report.folder.appending(path: "canvas.jpg")
        let rpc = try AppServer(executable)
        defer { rpc.close() }
        let key = thread.uuidString.lowercased()
        let read = try rpc.call("thread/read", ["threadId": key, "includeTurns": false])
        guard let meta = read["thread"] as? Object, meta["id"] as? String == key,
              let model = meta["model"] as? String, let cwd = meta["cwd"] as? String else {
            throw Failure("Can’t verify this Codex chat. Check the link on the Mac.")
        }
        let models = try rpc.call("model/list", ["limit": 100])
        guard let list = models["data"] as? [Object],
              let inputs = list.first(where: { $0["model"] as? String == model })?["inputModalities"] as? [String],
              inputs.contains("audio"), inputs.contains("image") else {
            throw Failure("Choose a Codex model that accepts audio and images.")
        }
        // No thread/start, fork, model change or sandbox/approval overrides.
        let session: Object
        do {
            session = try rpc.call("thread/resume", ["threadId": key, "excludeTurns": true, "cwd": cwd])
        } catch ServerError.activeWriter {
            // Only before turn/start, never after a timeout or an ambiguous result.
            willSubmit()
            try report.queue(thread: key, cli: executable)
            queued = true
            phase = "queued"
            started(true)
            return
        }
        guard let resumed = session["thread"] as? Object, resumed["id"] as? String == key,
              session["model"] as? String == model else {
            throw Failure("The Codex chat or model changed. Recheck the linked chat.")
        }
        let input = [
            ["type": "text", "text": report.instructions],
            ["type": "localAudio", "path": voice.path],
            ["type": "localImage", "path": (report.primary.first ?? frame).path]
        ]
        willSubmit()
        let reply = try rpc.call("turn/start", ["threadId": key, "clientUserMessageId": take.uuidString.lowercased(),
                                                 "input": input])
        guard let turn = reply["turn"] as? Object, let turnID = turn["id"] as? String,
              let status = turn["status"] as? String, ["completed", "inProgress"].contains(status) else {
            throw Failure("Codex didn’t start the turn. Check your chat.")
        }
        rpc.didStart()
        report.metric("started")
        started(false)
        if status == "completed" { phase = "completed"; return }
        var lastTotal = -1
        // Keep the local server alive while it processes this turn.
        while true {
            let event = try rpc.next()
            guard let params = event["params"] as? Object, params["threadId"] as? String == key else { continue }
            if event["method"] as? String == "thread/tokenUsage/updated",
               params["turnId"] as? String == turnID, let usage = params["tokenUsage"] as? Object,
               let total = (usage["total"] as? Object)?["totalTokens"] as? Int, total > lastTotal,
               let last = usage["last"] as? [String: Int] {
                usages.append(last)
                lastTotal = total
            }
            guard event["method"] as? String == "turn/completed",
                  let finished = params["turn"] as? Object, finished["id"] as? String == turnID else { continue }
            guard finished["status"] as? String == "completed" else {
                throw Failure("Codex didn’t finish the turn. Check the linked chat.")
            }
            phase = "completed"
            return
        }
    }

    private enum ServerError: Error { case activeWriter }
    typealias Object = [String: Any]
    private final class AppServer {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private var buffer = Data()
        private var counter = 0
        private var deadline: DispatchWorkItem?

        init(_ cli: URL, timeoutSeconds: Int = 50) throws {
            process.executableURL = cli
            process.arguments = ["app-server", "--stdio"]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            timeout(timeoutSeconds)
            do {
                _ = try call("initialize", ["clientInfo": ["name": "anyscribble", "version": "0.15"]])
                try send(["method": "initialized", "params": [:]])
            } catch {
                close()
                throw error
            }
        }
        private func timeout(_ seconds: Int) {
            deadline?.cancel()
            let item = DispatchWorkItem { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
            deadline = item
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds), execute: item)
        }
        func didStart() { timeout(3600) }
        func close() {
            deadline?.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
        func send(_ message: Object) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
        }
        func call(_ method: String, _ params: Object) throws -> Object {
            counter += 1
            try send(["method": method, "params": params, "id": counter])
            while true {
                let response = try next()
                guard response["id"] as? Int == counter else { continue }
                guard let result = response["result"] as? Object else {
                    if method == "thread/resume", let error = response["error"] as? Object,
                       error["code"] as? Int == -32600,
                       let message = error["message"] as? String, message.contains("already has an active writer") {
                        throw ServerError.activeWriter
                    }
                    throw Failure("Codex rejected \(method). Check the linked chat and sign-in.")
                }
                return result
            }
        }
        func next() throws -> Object {
            while true {
                while !buffer.contains(10) {
                    let chunk = output.fileHandleForReading.availableData
                    guard buffer.count < 64_000_000, !chunk.isEmpty else { throw Failure("Codex connection ended. Check the chat before retrying.") }
                    buffer.append(chunk)
                }
                guard let end = buffer.firstIndex(of: 10) else { continue }
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard !line.isEmpty, let message = try JSONSerialization.jsonObject(with: line) as? Object else { continue }
                if let id = message["id"], message["method"] != nil {
                    // A headless bridge must never approve actions on the user's behalf.
                    try send(["id": id, "error": ["code": -32601, "message": "Interactive request unavailable. Ask in the desktop chat."]])
                    continue
                }
                return message
            }
        }
    }
}
