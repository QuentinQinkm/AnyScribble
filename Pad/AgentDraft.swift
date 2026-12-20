import SwiftUI
import AVFoundation

@MainActor @Observable final class AgentDraft {
    private(set) var destination: String?
    private(set) var directory: SessionDirectory?
    private(set) var switching = false
    @ObservationIgnored private var recordingSession: String?
    @ObservationIgnored private var recordingUsesPicker = false

    func refreshSessions() {
        link?.signal(.refreshSessions)
    }

    func chooseSession(_ key: String?) {
        guard id == nil, !switching, let directory, directory.selected?.id != key else { return }
        #if targetEnvironment(simulator)
        if CommandLine.arguments.contains("--agent-test") {
            var next = directory
            next.selected = next.choices.first { $0.id == key }
            update(next, reply: true)
            return
        }
        #endif
        guard let link else { return }
        switching = true
        link.signal(.chooseSession(key))
    }

    private func update(_ value: SessionDirectory, reply: Bool) {
        directory = value
        destination = value.selected?.shortID
        if reply { switching = false }
    }

    func pinSession() {
        recordingSession = directory?.selected?.id
        recordingUsesPicker = directory != nil
    }

    private func announce(_ id: UUID, desktop: Bool) {
        if recordingUsesPicker {
            link?.signal(.startInSession(id, recordingSession, desktop: desktop))
        } else {
            link?.signal(desktop ? .desktopRecord(id) : .recording(id))
        }
    }

    #if targetEnvironment(simulator)
    func simulateSessions() {
        let a = AgentSession(id: "test0001", provider: "Codex", title: "Camera gestures", project: "Studio")
        let b = AgentSession(id: "test0002", provider: "Codex", title: "Mirror performance", project: "AnyScribble")
        update(SessionDirectory(recent: [a, b], selected: a), reply: false)
    }
    #endif
    private(set) var id: UUID?
    private(set) var sending = false
    private(set) var ready = false
    private(set) var retryMessage: String?
    @ObservationIgnored private var deliveryTimeout: Task<Void, Never>?
    @ObservationIgnored weak var link: Link?
    @ObservationIgnored private var movie: URL?
    @ObservationIgnored private var frame: CanvasFrame?

    @ObservationIgnored private var desktop = false
    #if targetEnvironment(simulator)
    func simulateRetry(_ recorder: Recorder) {
        beginDesktop()
        sending = true
        receive(.desktopRetry(id!, "Saved on Mac. Couldn’t prepare the recording."), recorder: recorder)
    }
    #endif
    func beginDesktop() {
        let key = UUID()
        id = key
        desktop = true
        announce(key, desktop: true)
    }

    func begin() {
        guard id == nil else { return }
        let next = UUID()
        id = next
        announce(next, desktop: false)
    }
    func attach(_ link: Link) {
        self.link = link
        if let id { link.signal(.recording(id)) }
        refreshSessions()
    }
    func finish(_ pad: Pad, send: Bool = false) {
        guard let id, !sending, pad.recorder.phase == .recording else { return }
        if desktop {
            sending = send
            pad.recorder.stop()
            return
        }
        if destination != nil { frame = pad.surface?.snapshot() }
        sending = send
        link?.signal(.stopped(id))
        pad.recorder.stop()
    }
    func completed(_ url: URL?, recorder: Recorder) {
        guard id != nil, let url, frame != nil, destination != nil else {
            if sending { recorder.message = "Saved on iPad. No frame or linked chat available." }
            discard()
            return
        }
        movie = url
        if sending { transfer(recorder) }
        else { ready = true; recorder.message = nil }
    }
    func sendAll(_ pad: Pad) {
        guard !sending, destination != nil else { return }
        if pad.recorder.phase == .recording { finish(pad, send: true) }
        else if ready { sending = true; transfer(pad.recorder) }
    }
    private func transfer(_ recorder: Recorder) {
        if desktop, let id {
            ready = false
            sending = true
            recorder.message = nil
            retryMessage = nil
            #if targetEnvironment(simulator)
            if CommandLine.arguments.contains("--retry-test") {
                receive(.receipt(id, true, "Simulated retry accepted"), recorder: recorder)
                return
            }
            #endif
            link?.signal(.desktopSend(id))
            deliveryTimeout?.cancel()
            deliveryTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(75)) } catch { return }
                guard let self, self.id == id, self.sending else { return }
                self.discard()
                recorder.message = "Delivery unconfirmed. Check the chat before retrying."
            }
            return
        }
        guard let id, let movie, let frame else { discard(); return }
        ready = false
        recorder.message = nil
        Task {
            do {
                let (audio, image, evidence) = try await Task.detached(priority: .userInitiated) {
                    let audio = try await VoiceFile.read(movie)
                    let evidence = (try? await Evidence.make(movie: movie)) ?? []
                    return (audio, try Movie.annotatedJPEG(frame), evidence)
                }.value
                guard self.id == id else { return }
                guard image.count <= 6_000_000 else { throw MovieError.encode }
                #if targetEnvironment(simulator)
                if CommandLine.arguments.contains("--agent-test") {
                    guard audio.starts(with: Data("RIFF".utf8)), audio.count > 1000,
                          evidence.contains(where: { $0.role == .key }),
                          image.starts(with: [0xff,0xd8,0xff]) else { throw MovieError.noSamples }
                    receive(.receipt(id, true, "Simulated audio and frame sent"), recorder: recorder)
                    return
                }
                #endif
                guard let link else { throw MovieError.encode }
                for i in stride(from: 0, to: audio.count, by: AgentSignal.chunk) {
                    guard self.id == id, self.link === link else { return }
                    link.signal(.audio(id, audio.subdata(in: i..<min(i + AgentSignal.chunk, audio.count))))
                    await Task.yield()
                }
                guard self.id == id, self.link === link else { return }
                for item in evidence {
                    guard self.id == id, self.link === link else { return }
                    link.signal(.evidence(id, item))
                    await Task.yield()
                }
                guard self.id == id, self.link === link else { return }
                link.signal(.submit(id, image))
                try await Task.sleep(for: .seconds(75))
                guard self.id == id, sending else { return }
                discard()
                recorder.message = "Delivery unconfirmed. Check the linked chat before trying again."
            } catch {
                guard self.id == id else { return }
                discard()
                recorder.message = "Saved on iPad. " + error.localizedDescription
            }
        }
    }
    func discard() {
        deliveryTimeout?.cancel()
        deliveryTimeout = nil
        retryMessage = nil
        if let id { link?.signal(.end(id)) }
        id = nil
        desktop = false
        ready = false
        sending = false
        frame = nil
        movie = nil
    }
    func disconnect() {
        link = nil
        destination = nil
        directory = nil
        switching = false
        discard()
    }
    func receive(_ signal: AgentSignal, recorder: Recorder) {
        switch signal {
        case let .destination(value) where directory == nil: destination = value
        case let .sessions(value, reply):
            update(value, reply: reply)
            if reply { recorder.message = value.issue }
        case let .sessionMismatch(key) where id == key:
            let error = "Chat changed. Check the destination and record again."
            if desktop { recorder.failDesktop(error) }
            else { discard(); recorder.stop(); recorder.message = error }
        case let .desktopReady(key) where desktop && key == id:
            recorder.desktopReady()
        case let .desktopSaved(key) where desktop && key == id:
            recorder.desktopSaved()
            guard destination != nil else { discard(); return }
            if sending { transfer(recorder) }
            else { ready = true; recorder.message = nil }
        case let .desktopRetry(key, message) where desktop && key == id && sending:
            deliveryTimeout?.cancel()
            sending = false
            ready = true
            retryMessage = message
        case let .desktopFailed(key, message) where desktop && key == id:
            recorder.failDesktop(message)
        case let .receipt(key, _, message) where id == key && sending:
            discard()
            recorder.message = message
        default: break
        }
    }
}
