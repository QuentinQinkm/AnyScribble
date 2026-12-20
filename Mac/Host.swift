import SwiftUI
import Network

@MainActor @Observable final class Host {
    let agent = AgentPanel()
    var status = "Your screen is private."
    var code = ""
    var paired = false
    var sharing = false
    private(set) var clicks = false
    private(set) var extended = false
    private let pointer = Pointer()
    private let ink = DesktopInk()
    private var virtual: VirtualScreen?
    private var sharedID: CGDirectDisplayID?
    private var sharedFrame: CGRect?
    private var lecture = true
    private var saved = PairStore.load()
    var remembered: Bool { saved != nil }
    var waiting: Bool { listener != nil }
    private var listener: NWListener?
    private var peer: Link?
    private var capture: Capture?
    private var cursor: CursorStream?
    private var detail: Capture?
    private var detailTask: Task<Void, Never>?
    private var detailID: UInt32?
    private var detailLive = false
    private var receivedFrame = false
    private var startup: Task<Void, Never>?

    func resume() {
        if remembered && !waiting && !paired { pair() }
    }
    func forget() {
        stop()
        if PairStore.forget() {
            saved = nil
            status = "iPad forgotten."
        } else {
            status = "Couldn't remove the saved iPad from Keychain."
        }
    }
    func pair() {
        guard listener == nil, peer == nil else { return }
        let code = saved ?? Link.newCode()
        do {
            let listener = try NWListener(using: Link.parameters(code))
            listener.service = NWListener.Service(name: Link.name(code), type: Link.service)
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener, self.peer == nil
                    else { connection.cancel(); return }
                    self.accept(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    if case let .failed(error) = state, self?.listener === listener {
                        self?.stop(error.localizedDescription)
                    }
                }
            }
            self.listener = listener
            self.code = remembered ? "" : code
            status = remembered ? "Waiting for your saved iPad. Open AnyScribble there." : "Enter this one-time code on the iPad."
            listener.start(queue: .main)
        } catch { stop(error.localizedDescription) }
    }
    private func accept(_ connection: NWConnection) {
        let link = Link(connection)
        peer = link
        agent.onDelivered = { [weak self] id in self?.ink.clearSent(id) }
        link.ready = { [weak self] in
            guard let self else { return }
            self.paired = true
            if !self.remembered { self.agent.select(nil) }
            if let peer = self.peer { self.agent.attach(peer, allowRecent: self.remembered) }
            self.code = ""
            self.listener?.cancel()
            self.listener = nil
            self.status = "iPad connected. Choose Mirror to share your main display."
        }
        link.ended = { [weak self] message in
            guard let self else { return }
            self.stop(message)
            self.resume()
        }
        link.received = { [weak self] data in
            guard let self else { return }
            guard let change = try? JSONDecoder().decode(Change.self, from: data) else {
                if self.receivedFrame, let zoom = try? JSONDecoder().decode(ZoomSignal.self, from: data) {
                    self.zoom(zoom)
                } else if let signal = try? JSONDecoder().decode(AgentSignal.self, from: data) {
                    self.agent.receive(signal, source: self.receivedFrame ? self.capture?.source : nil)
                }
                return
            }
            if case .ack = change { self.capture?.acknowledge(); return }
            guard self.receivedFrame else { return }
            if case let .pointer(phase, sample) = change {
                guard self.clicks, !self.lecture, let id = self.sharedID else { return }
                self.pointer.receive(phase, sample, on: id)
                return
            }
            if case let .lecture(active) = change {
                self.pointer.release()
                self.lecture = active
            } else if !self.lecture { return }
            guard let id = self.sharedID, let screen = self.screen(id) else { return }
            self.ink.receive(change, on: screen, take: self.agent.stopped ? nil : self.agent.take)
            self.agent.log(change)
        }
        link.start()
    }
    private func sendZoom(_ signal: ZoomSignal) {
        if let data = try? JSONEncoder().encode(signal) { peer?.send(data) }
    }

    private func endDetail() {
        detailTask?.cancel()
        detailTask = nil
        detail?.stop()
        detail = nil
        detailID = nil
        if detailLive { capture?.pausePreview(false) }
        detailLive = false
    }

    private func zoom(_ signal: ZoomSignal) {
        guard let capture else { return }
        switch signal {
        case let .detailAck(id) where id == detailID:
            if !detailLive {
                detailLive = true
                capture.pausePreview(true)
            }
            detail?.acknowledge()
        case let .detailCancel(id) where id == detailID:
            endDetail()
        case let .request(id, visible):
            endDetail()
            guard let region = capture.region(for: visible) else { sendZoom(.unavailable(id)); return }
            let crop = Capture()
            detail = crop
            detailID = id
            var first = true
            crop.frame = { [weak self, weak crop] frame in
                guard let self, let crop, self.detail === crop else { return }
                if first {
                    first = false
                    self.sendZoom(.ready(id, region.normalized))
                }
                var packet = frame
                packet[packet.startIndex] = ZoomSignal.tag
                self.peer?.send(packet)
            }
            crop.failed = { [weak self, weak crop] _ in
                guard let self, let crop, self.detail === crop else { return }
                self.endDetail()
                self.sendZoom(.unavailable(id))
            }
            detailTask = Task { [weak self] in
                do {
                    try await crop.startDetail(of: capture, region: region)
                    try await Task.sleep(for: .seconds(3))
                    if self?.detail === crop, self?.detailLive == false { crop.failed("No detail frame") }
                } catch {
                    if !Task.isCancelled { crop.failed(error.localizedDescription) }
                }
            }
        default: break
        }
    }

    private func notifyControls() {
        if let data = try? JSONEncoder().encode(HostControls(mouseEnabled: clicks, extended: extended, desktopInk: true)) {
            peer?.send(data)
        }
    }
    func toggleClicks() {
        guard sharing else { return }
        if clicks {
            pointer.release()
            clicks = false
        } else {
            guard CGPreflightPostEventAccess() || CGRequestPostEventAccess() else {
                status = "Allow AnyScribbleMac in Privacy & Security → Accessibility, then enable clicks again."
                return
            }
            clicks = true
        }
        status = extended ? "Sharing the iPad desktop." : "Sharing the main display."
        notifyControls()
    }
    private func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }
    func displayChanged() {
        guard let id = sharedID, let sharedFrame else { return }
        if screen(id)?.frame != sharedFrame || CGDisplayIsInMirrorSet(id) != 0 && extended {
            stop("The shared display changed. Reconnect to resume.")
        }
    }
    func share(extend: Bool) {
        guard paired, !sharing else { return }
        sharing = true
        extended = extend
        status = extend ? "Creating the iPad desktop…" : "Starting capture…"
        var id = CGMainDisplayID()
        if extend {
            let extra = VirtualScreen()
            guard extra.create() else {
                endCapture("Couldn’t create the iPad display. Try Mirror instead.")
                return
            }
            virtual = extra
            id = extra.displayID
        }
        let video = Capture()
        capture = video
        startup = Task { [self, video] in
            for _ in 0..<40 {
                if Task.isCancelled { return }
                if screen(id) != nil && CGDisplayIsActive(id) != 0 { break }
                try? await Task.sleep(for: .milliseconds(75))
            }
            guard !Task.isCancelled, capture === video else { return }
            guard let screen = screen(id), !extend || (id != CGMainDisplayID() && CGDisplayIsInMirrorSet(id) == 0)
            else {
                endCapture("The extra desktop didn’t become available. Try Mirror instead.")
                return
            }
            self.sharedID = id
            self.sharedFrame = screen.frame
            video.frame = { [weak self, weak video] data in
                guard let self, let video, self.capture === video else { return }
                if !self.receivedFrame {
                    self.receivedFrame = true
                    let target = extend ? "Extended desktop" : "Main display"
                    self.status = "\(target) • \(Int(screen.frame.width)) × \(Int(screen.frame.height)) pt"
                    self.notifyControls()
                    if let peer = self.peer {
                        let cursor = CursorStream(main: peer)
                        self.cursor = cursor
                        let bounds = screen.frame
                        cursor.start {
                            let mouse = NSEvent.mouseLocation
                            let x = mouse.x - bounds.minX, y = bounds.maxY - mouse.y
                            guard x >= 0, x < bounds.width, y >= 0, y < bounds.height else { return nil }
                            return CGPoint(x: x / bounds.width, y: y / bounds.height)
                        }
                    }
                }
                self.peer?.send(data)
            }
            video.failed = { [weak self, weak video] message in
                guard let self, let video, self.capture === video else { return }
                if !self.receivedFrame { self.endCapture(message) } else { self.stop(message) }
            }
            do { try await video.start(displayID: id) }
            catch { if !Task.isCancelled { endCapture(error.localizedDescription) } }
        }
    }
    private func endCapture(_ message: String) {
        startup?.cancel()
        startup = nil
        ink.removeAll()
        pointer.release()
        clicks = false
        sharedID = nil
        sharedFrame = nil
        cursor?.stop()
        cursor = nil
        endDetail()
        capture?.stop()
        capture = nil
        receivedFrame = false
        virtual?.invalidate()
        virtual = nil
        extended = false
        lecture = true
        sharing = false
        status = message
    }
    func stop(_ message: String = "Your screen is private.") {
        agent.detach()
        endCapture(message)
        listener?.cancel()
        listener = nil
        peer?.ended = { _ in }
        peer?.close()
        peer = nil
        code = ""
        paired = false
        sharing = false
        status = message
    }
}

@main struct HostApp: App {
    @State private var host = Host()
    var body: some Scene {
        Window("AnyScribble", id: "host") {
            HostPanel(host: host)
                .onAppear { host.resume() }
                .onDisappear { host.stop() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                    host.displayChanged()
                }
        }.windowResizability(.contentSize)
        MenuBarExtra("AnyScribble", systemImage: host.agent.take != nil ? "mic.fill" : (host.sharing ? "record.circle.fill" : "pencil.tip")) {
            Text(host.status)
            Button("End Session") { host.stop() }.disabled(!host.paired && !host.waiting)
            if host.remembered {
                Button("Forget iPad", role: .destructive) { host.forget() }
            }
            Button("Quit AnyScribble") { host.stop(); NSApp.terminate(nil) }
        }
    }
}
struct HostPanel: View {
    var host: Host
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("AnyScribble", systemImage: "pencil.and.scribble").font(.title.bold())
            Text(host.status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !host.code.isEmpty {
                Text(verbatim: stride(from: 0, to: 20, by: 4).map { String(host.code.dropFirst($0).prefix(4)) }.joined(separator: " "))
                    .font(.system(size: 21, weight: .semibold, design: .monospaced)).textSelection(.enabled)
            }
            if host.paired { ChatDestination(agent: host.agent) }
            if host.sharing {
                HStack {
                    Label("Desktop ink", systemImage: "pencil.tip")
                    Spacer()
                    Button(host.clicks ? "Disable Pencil clicks" : "Enable Pencil clicks") { host.toggleClicks() }
                }
                Text(host.clicks ? "Pointer mode can click and drag on this display. Lecture mode only draws." : "Pencil clicks are off. Enable them to use Pointer mode as a mouse.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(host.paired ? "Draw with Apple Pencil. Drag with one finger or pinch to zoom on the iPad." : "Sharing stays off until you start it. Use Record on the iPad for voice and ink.").font(.callout)
            }
            HStack {
                if host.paired && !host.sharing {
                    Button("Mirror") { host.share(extend: false) }.buttonStyle(.borderedProminent)
                    Menu("More", systemImage: "ellipsis.circle") {
                        Button("Extend to iPad") { host.share(extend: true) }
                    }.labelStyle(.iconOnly)
                }
                if !host.code.isEmpty {
                    Button("Copy Code") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(host.code, forType: .string)
                    }
                }
                if host.paired || host.waiting {
                    Button(host.paired ? "End Session" : "Cancel") { host.stop() }
                } else {
                    Button(host.remembered ? "Connect iPad" : "Pair iPad") { host.pair() }.buttonStyle(.borderedProminent)
                }
            }.controlSize(.large)
        }.padding(26).frame(width: 480, alignment: .leading)
    }
}
