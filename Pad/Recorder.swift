import SwiftUI
import AVFoundation

@MainActor @Observable final class Recorder {
    enum Phase { case idle, permission, starting, recording, saving }
    private(set) var phase = Phase.idle
    private(set) var latest: [URL] = []
    private(set) var since = Date()
    var message: String?
    var denied = false
    @ObservationIgnored private var movie: Movie?
    @ObservationIgnored private var mic: Microphone?
    @ObservationIgnored private weak var remote: AgentDraft?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var clock: CADisplayLink?
    @ObservationIgnored private weak var surface: Surface?
    @ObservationIgnored private var zero: Double = 0
    @ObservationIgnored private var pendingLive = false
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var nextCapture = 0.0
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var lastArea: CGRect?
    @ObservationIgnored private var lastSize: CGSize?
    @ObservationIgnored private var background: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var attempt = UUID()

    func record(_ pad: Pad) {
        guard phase == .idle, pad.draft.id == nil, !pad.draft.switching else { return }
        pad.draft.pinSession()
        pendingLive = false
        denied = false
        message = nil
        phase = .permission
        let token = UUID()
        attempt = token
        Task { [self] in
            var granted = false
            #if targetEnvironment(simulator)
            granted = CommandLine.arguments.contains("--test-tone")
            #endif
            if !granted { granted = await AVCaptureDevice.requestAccess(for: .audio) }
            guard attempt == token, phase == .permission else { return }
            guard granted else {
                phase = .idle
                denied = true
                message = "Microphone access is off. Enable it in Settings to record."
                return
            }
            if pad.desktopInk && pad.live {
                startDesktop(pad.draft)
                return
            }
            guard let surface = pad.surface, let frame = surface.snapshot() else {
                phase = .idle
                message = "Wait for the canvas to appear and try again."
                return
            }
            phase = .starting
            self.surface = surface
            let movie = Movie()
            self.movie = movie
            movie.started = { [weak self] zero in
                guard let self, self.phase == .starting else { return }
                self.zero = zero
                self.since = Date(timeIntervalSinceNow: zero - ProcessInfo.processInfo.systemUptime)
                self.phase = .recording
                pad.draft.begin()
                if self.pendingLive { self.enteredLive() }
                self.busy = false
                self.lastArea = nil
                self.nextCapture = 0
                self.lastTick = 0
                // Keep input/animation refresh independent of the 24 fps movie.
                let clock = CADisplayLink(target: self, selector: #selector(self.tick(_:)))
                let hz = Float(surface.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
                clock.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, hz), maximum: hz, preferred: hz)
                clock.add(to: .main, forMode: .common)
                self.clock = clock
            }
            movie.done = { [weak self] result in
                guard let self else { return }
                self.clock?.invalidate()
                self.clock = nil
                self.movie = nil
                self.phase = .idle
                switch result {
                case let .success(urls):
                    self.latest = urls
                    self.message = "Saved in Files › On My iPad › AnyScribble › Recordings"
                    pad.draft.completed(urls.first, recorder: self)
                case let .failure(error):
                    pad.draft.discard()
                    self.message = error.localizedDescription
                }
                self.endBackgroundTask()
            }
            movie.begin(frame: frame, live: pad.live)
        }
    }
    private func startDesktop(_ draft: AgentDraft) {
        phase = .starting
        latest = []
        let mic = Microphone()
        self.mic = mic
        remote = draft
        mic.started = { [weak self, weak mic] in
            guard let self, let mic, self.mic === mic, self.phase == .starting else { return }
            self.since = Date()
            draft.beginDesktop()
        }
        mic.packet = { [weak self, weak mic] data in
            guard let self, let mic, self.mic === mic, let id = draft.id else { return }
            draft.link?.signal(.pcm(id, data))
        }
        mic.failed = { [weak self, weak mic] in
            guard let self, let mic, self.mic === mic else { return }
            self.failDesktop("iPad microphone interrupted. Check the Mac recording.")
        }
        waitForMac()
        mic.start()
    }
    private func waitForMac() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.failDesktop("Mac didn’t respond. Check the recording on Mac.")
        }
    }
    func desktopReady() {
        guard phase == .starting, remote != nil else { return }
        timeout?.cancel()
        phase = .recording
    }
    func desktopSaved() {
        guard remote != nil else { return }
        timeout?.cancel()
        mic?.stop()
        mic = nil
        remote = nil
        phase = .idle
        message = "Saved on Mac in AnyScribble › Recordings"
        endBackgroundTask()
    }
    func failDesktop(_ reason: String?) {
        guard let draft = remote else { return }
        desktopSaved()
        draft.discard()
        message = reason
    }
    @objc private func tick(_ clock: CADisplayLink) {
        // Measure UI scheduling separately from network and movie frame rates.
        let tick = CACurrentMediaTime()
        if lastTick > 0, tick - lastTick > 0.050 {
            movie?.journal([JournalEntry(event: "uiGap", seconds: ProcessInfo.processInfo.systemUptime - zero,
                                         callbackGapMs: (tick - lastTick) * 1000)])
        }
        lastTick = tick
        let now = clock.targetTimestamp
        guard now + 0.001 >= nextCapture, phase == .recording, !busy,
              let frame = surface?.snapshot() else { return }
        if now - nextCapture >= 1.0 / 24 { nextCapture = now }
        nextCapture += 1.0 / 24
        busy = true
        geometry(area: frame.area, size: frame.size)
        movie?.append(frame) { [weak self] in self?.busy = false }
    }
    func log(_ event: String, samples: [Sample] = [], tool: Tool? = nil, index: Int? = nil, mode: String? = nil, frame: Int? = nil) {
        guard phase == .recording, movie != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if samples.isEmpty {
            movie?.journal([JournalEntry(event: event, seconds: now - zero, tool: tool?.rawValue, uptime: now, strokeIndex: index, mode: mode, frame: frame)])
        } else {
            movie?.journal(samples.map { s in
                JournalEntry(event: event, seconds: max(0, s.time - zero), x: s.x, y: s.y,
                             force: s.force, tool: tool?.rawValue, uptime: s.time, strokeIndex: index, mode: mode, frame: frame,
                             inputAgeMs: event == "down" ? max(0, (now - s.time) * 1000) : nil, nib: s.nib)
            })
        }
    }
    func enteredLive() {
        if phase == .starting { pendingLive = true; return }
        guard phase == .recording, let frame = surface?.snapshot() else { return }
        movie?.journal([JournalEntry(event: "source", seconds: max(0, frame.uptime - zero),
                                     viewport: frame.area, canvas: frame.size, source: "live")])
    }
    private func geometry(area: CGRect, size: CGSize) {
        guard area != lastArea || size != lastSize else { return }
        lastArea = area
        lastSize = size
        movie?.journal([JournalEntry(event: "view", seconds: ProcessInfo.processInfo.systemUptime - zero,
                                    viewport: area, canvas: size)])
    }
    func stop() {
        if phase == .permission { attempt = UUID(); phase = .idle; return }
        guard phase == .recording || phase == .starting else { return }
        if remote != nil && phase == .starting { failDesktop(nil); return }
        phase = .saving
        clock?.invalidate()
        clock = nil
        background = UIApplication.shared.beginBackgroundTask(withName: "Finish AnyScribble movie") { [weak self] in
            self?.endBackgroundTask()
        }
        if let mic, let remote, let id = remote.id {
            waitForMac()
            mic.stop { [weak self] in
                guard self?.remote === remote, remote.id == id else { return }
                remote.link?.signal(.desktopStop(id))
            }
        } else {
            movie?.finish()
        }
    }
    private func endBackgroundTask() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}
