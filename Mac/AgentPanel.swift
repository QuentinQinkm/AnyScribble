import SwiftUI

@MainActor @Observable final class AgentPanel {
    private(set) var target: UUID?
    private(set) var directory = SessionDirectory()
    @ObservationIgnored private var allowRecent = false
    @ObservationIgnored private var pickerConnected = false
    private(set) var take: UUID?
    private(set) var stopped = false
    private(set) var submitting = false
    var notice: String?
    var input = ""
    @ObservationIgnored private var desktop: DesktopMovie?
    @ObservationIgnored private var saved: URL?
    @ObservationIgnored private var audio = Data()
    @ObservationIgnored private var invalid = false
    @ObservationIgnored private var frames = [EvidenceFrame]()
    @ObservationIgnored weak var peer: Link?
    @ObservationIgnored var onDelivered: ((UUID) -> Void)?
    @ObservationIgnored private var submittingID: UUID?

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--codex-thread"), i+1 < args.count, ChatQueue.executable != nil {
            target = ChatQueue.threadID(args[i+1])
        }
    }
    var suffix: String? { target.map { String($0.uuidString.lowercased().suffix(8)) } }
    func attach(_ link: Link, allowRecent: Bool = false) {
        peer = link
        self.allowRecent = allowRecent
        directory = SessionDirectory(selected: target.map { ChatQueue.session($0) })
        pickerConnected = false
        link.signal(.destination(suffix))
    }

    private func publish(choiceReply: Bool = false) {
        if pickerConnected {
            peer?.signal(.sessions(directory, choiceReply: choiceReply))
        } else {
            peer?.signal(.destination(suffix))
        }
    }

    private func refreshSessions() {
        guard allowRecent, let peer, !directory.refreshing else { return }
        pickerConnected = true
        directory.issue = nil
        guard let cli = ChatQueue.executable else {
            directory.issue = "Install Codex CLI on the Mac."
            publish()
            return
        }
        directory.refreshing = true
        publish()
        Task { [weak self, weak peer] in
            let result = await Task.detached(priority: .utility) {
                try? ChatQueue.recentSessions(executable: cli)
            }.value
            guard let self, let peer, self.peer === peer, self.allowRecent else { return }
            self.directory.refreshing = false
            if let result {
                self.directory.recent = result
                if let match = result.first(where: { $0.id == self.directory.selected?.id }) {
                    self.directory.selected = match
                }
            } else {
                self.directory.issue = "Couldn’t refresh chats. Check Codex on the Mac."
            }
            self.publish()
        }
    }

    private func chooseSession(_ key: String?) {
        guard pickerConnected, allowRecent else { return }
        guard take == nil, !submitting else {
            directory.issue = "Finish the current take or submission first."
            publish(choiceReply: true)
            return
        }
        if let key {
            guard directory.choices.contains(where: { $0.id == key }), let id = UUID(uuidString: key) else {
                directory.issue = "That chat is no longer listed. Refresh and choose again."
                publish(choiceReply: true)
                return
            }
            select(id, choiceReply: true)
        } else {
            select(nil, choiceReply: true)
        }
    }
    func detach() {
        peer = nil
        allowRecent = false
        pickerConnected = false
        directory = SessionDirectory()
        clear()
        input = ""
        notice = nil
    }
    func select(_ id: UUID?, choiceReply: Bool = false) {
        guard take == nil, !submitting else { return }
        target = id
        directory.selected = id.map { key in
            directory.choices.first { $0.id == key.uuidString.lowercased() } ?? ChatQueue.session(key)
        }
        directory.issue = nil
        input = ""
        notice = nil
        publish(choiceReply: choiceReply)
    }
    private func clear() {
        desktop?.stop()
        desktop = nil
        saved = nil
        audio = Data()
        frames = []
        invalid = false
        take = nil
        stopped = false
    }
    func log(_ change: Change) {
        if !stopped { desktop?.mark(change) }
    }
    func receive(_ event: AgentSignal, source: DesktopSource? = nil) {
        switch event {
        case .refreshSessions:
            refreshSessions()
        case let .chooseSession(key):
            chooseSession(key)
        case let .startInSession(id, expected, desktop):
            guard pickerConnected, take == nil, expected == target?.uuidString.lowercased() else {
                peer?.signal(.sessionMismatch(id))
                publish()
                return
            }
            receive(desktop ? .desktopRecord(id) : .recording(id), source: source)
        case let .desktopRecord(id):
            guard take == nil, let source else {
                peer?.signal(.desktopFailed(id, "Wait for the Mac display to be ready."))
                return
            }
            take = id
            notice = nil
            let movie = DesktopMovie(id: id, source: source)
            desktop = movie
            movie.ready = { [weak self] in
                guard let self, self.take == id, !self.stopped else { return }
                self.peer?.signal(.desktopReady(id))
            }
            movie.done = { [weak self] result in
                guard let self, self.take == id else { return }
                self.desktop = nil
                switch result {
                case let .success(url):
                    self.saved = url
                    self.stopped = true
                    self.notice = "Saved in AnyScribble › Recordings"
                    self.peer?.signal(.desktopSaved(id))
                case let .failure(error):
                    self.notice = error.localizedDescription
                    self.peer?.signal(.desktopFailed(id, error.localizedDescription))
                    self.clear()
                }
            }
            movie.start()
        case let .pcm(id, data) where take == id && !stopped:
            desktop?.audio(data)
        case let .desktopStop(id) where take == id && desktop != nil && !stopped:
            stopped = true
            desktop?.stop()
        case let .desktopSend(id) where take == id && stopped:
            guard let url = saved else { return }
            submit(id) { try await DesktopMovie.media(at: url) }
        case let .recording(id):
            guard take == nil else { return }
            take = id
            notice = nil
        case let .end(id) where take == id:
            clear()
        case let .stopped(id) where take == id && desktop == nil:
            stopped = true
        case let .audio(id, chunk) where take == id && stopped:
            guard !invalid, chunk.count <= AgentSignal.chunk,
                  audio.count + chunk.count <= AgentSignal.maxAudio else {
                invalid = true
                audio = Data()
                return
            }
            audio.append(chunk)
        case let .evidence(id, frame) where take == id && stopped:
            guard frame.valid, frames.count < 3 * Moment.limit else { invalid = true; return }
            frames.append(frame)
        case let .submit(id, image):
            guard take == id, stopped, desktop == nil, saved == nil else { return }
            let voice = audio, evidence = frames
            submit(id) { (voice, image, evidence) }
        default: break
        }
    }

    private func failed(_ id: UUID, _ reason: String, retry: Bool) {
        guard take == id else { return }
        if saved != nil && retry {
            notice = "Saved on Mac. " + reason
            peer?.signal(.desktopRetry(id, "Saved on Mac. " + reason))
        } else {
            notice = (saved == nil ? "Saved on iPad. " : "Saved on Mac. ") + reason
            peer?.signal(.receipt(id, false, notice ?? reason))
            clear()
        }
    }

    private func submit(_ id: UUID, media: @escaping @Sendable () async throws -> (Data, Data, [EvidenceFrame])) {
        guard let peer, submittingID != id else { return }
        guard !submitting else { failed(id, "Codex is busy. Retry shortly.", retry: true); return }
        guard !invalid, let target, let executable = ChatQueue.executable else {
            failed(id, "Check the Codex link.", retry: false)
            return
        }
        notice = nil
        submitting = true
        submittingID = id
        let suffix = self.suffix ?? ""
        let accepted: @MainActor @Sendable (Bool) -> Void = { [weak self, weak peer] queued in
            guard let self, let peer, self.peer === peer else { return }
            self.onDelivered?(id)
            if self.take == id { self.clear() }
            let message = (queued ? "Queued for Codex · " : "Sent to Codex · ") + suffix
            self.notice = message
            peer.signal(.receipt(id, true, message))
        }
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> (String, Bool)? in
                // Only offer Retry when no delivery could have happened.
                var attempted = false
                do {
                    let (voice, image, evidence) = try await media()
                    try ChatQueue.run(thread: target, take: id, audio: voice, image: image, executable: executable,
                                      evidence: evidence, willSubmit: { attempted = true }) { queued in
                        DispatchQueue.main.async { accepted(queued) }
                    }
                    return nil
                } catch let error as VoiceFile.Failure {
                    return (error.localizedDescription, false)
                } catch {
                    if attempted { return ("Delivery unconfirmed. Check the chat before resending.", false) }
                    if let error = error as? ChatQueue.Failure { return (error.localizedDescription, true) }
                    return ("Couldn’t prepare the recording. Try again.", true)
                }
            }.value
            submitting = false
            submittingID = nil
            guard self.peer === peer, let (message, retry) = failure else { return }
            if take == id { failed(id, message, retry: retry) }
            else if take == nil { notice = message }
        }
    }
}

struct ChatDestination: View {
    @Bindable var agent: AgentPanel
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let suffix = agent.suffix {
                HStack {
                    Label(agent.directory.selected?.title ?? "Codex", systemImage: "bubble.left.fill")
                        .lineLimit(1).help(agent.target?.uuidString ?? "")
                    Text("Codex · \(suffix)").font(.caption).foregroundStyle(.secondary).fixedSize()
                    Spacer()
                    Button("Unlink") { agent.select(nil) }.disabled(agent.take != nil || agent.submitting)
                }
            } else {
                HStack {
                    TextField("Codex chat link or ID", text: $agent.input)
                    Button("Link Chat") { agent.select(ChatQueue.threadID(agent.input)) }
                        .disabled(ChatQueue.threadID(agent.input) == nil || ChatQueue.executable == nil)
                }.disabled(agent.take != nil || agent.submitting)
                Text(ChatQueue.executable == nil ? "Install Codex CLI to link a chat." : "Choose a recent chat on your saved iPad or paste a Codex chat link here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if agent.take != nil {
                Label(agent.stopped ? (agent.submitting ? "Sending…" : "Recording stopped") : "Recording from iPad", systemImage: agent.stopped ? "stop.fill" : "mic.fill")
                    .foregroundStyle(agent.stopped ? Color.secondary : .red)
            }
            if let notice = agent.notice { Text(notice).font(.callout).foregroundStyle(.orange) }
        }
    }
}
