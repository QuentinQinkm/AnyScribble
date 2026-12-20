import SwiftUI
import Network
import AVFoundation

@MainActor @Observable final class Pad {
    let recorder = Recorder()
    let draft = AgentDraft()
    static let widths: [CGFloat] = [1, 2, 3, 5]
    var thickness: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "inkWidth")
        return Pad.widths.contains(saved) ? saved : 2
    }() {
        didSet { UserDefaults.standard.set(thickness, forKey: "inkWidth") }
    }
    var tool = Tool.pen {
        didSet { if tool != oldValue { recorder.log("tool", tool: tool) } }
    }
    var lecture = true
    var mouseEnabled = false
    var extended = false
    var desktopInk = false
    var canUndo = false
    @ObservationIgnored private(set) var frameNumber = 0
    func toggleLecture() { surface?.edit(.lecture(!lecture)) }
    var status = "Practice"
    var paired = false
    var busy = false
    var live = false
    var mirroring: Bool { live && !extended }
    var count = 0
    var error: String?
    var zoom = 1.0
    @ObservationIgnored weak var surface: Surface?
    @ObservationIgnored private var peer: Link?
    @ObservationIgnored private var activeDecoder: VideoDecoder?
    @ObservationIgnored private var cursorLink: Link?
    @ObservationIgnored private var cursorSequence: UInt32 = 0
    private var saved = PairStore.load()
    var remembered: Bool { saved != nil }
    @ObservationIgnored private var browser: NWBrowser?
    var code = ""
    func resume() {
        #if targetEnvironment(simulator)
        if CommandLine.arguments.contains("--agent-test") {
            if !paired {
                connected()
                draft.simulateSessions()
                display(Practice.image)
                if CommandLine.arguments.contains("--retry-test") {
                    desktopInk = true
                    draft.simulateRetry(recorder)
                }
            }
            return
        }
        if CommandLine.arguments.contains("--paired-test") {
            connected()
            return
        }
        #endif
        #if DEBUG
        if let key = StreamProbe.key {
            if peer == nil && browser == nil { discover(key, manual: true) }
            return
        }
        #endif
        guard let saved, peer == nil, browser == nil else { return }
        discover(saved, manual: false)
    }

    // Bonjour can report the same Mac on the LAN and Apple's direct wireless
    // link. Give the direct route a short head start, never require it.
    private func discover(_ key: String, manual: Bool) {
        guard peer == nil else { return }
        browser?.cancel()
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let search = NWBrowser(for: .bonjour(type: Link.service, domain: "local."), using: params)
        browser = search
        var waitingForDirect = false
        let fallback = { [weak self, weak search] in
            guard !waitingForDirect else { return }
            waitingForDirect = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak search] in
                guard let self, let search, self.browser === search else { return }
                self.open(key)
            }
        }
        if manual {
            busy = true
            status = "Connecting…"
            error = nil
            fallback()
        }
        search.browseResultsChangedHandler = { [weak self, weak search] results, _ in
            MainActor.assumeIsolated {
                guard let self, let search, self.browser === search, self.peer == nil else { return }
                for result in results {
                    guard case let .service(name, type, domain, _) = result.endpoint, name == Link.name(key) else { continue }
                    if let direct = result.interfaces.first(where: { $0.name.hasPrefix("awdl") }) {
                        self.open(key, endpoint: .service(name: name, type: type, domain: domain, interface: direct))
                        return
                    }
                    fallback()
                }
            }
        }
        search.start(queue: .main)
    }

    func forget() {
        if PairStore.forget() {
            saved = nil
            disconnect()
        } else {
            error = "Could not forget the Mac. Try again after unlocking."
        }
    }

    func reconnect() {
        guard let saved else { return }
        discover(saved, manual: true)
    }

    var cleanCode: String { code.uppercased().filter { Link.alphabet.contains($0) } }
    func connect() {
        guard cleanCode.count == 20 else { return }
        discover(cleanCode, manual: true)
    }
    private func open(_ secret: String, endpoint discovered: NWEndpoint? = nil) {
        guard peer == nil else { return }
        browser?.cancel()
        browser = nil
        error = nil
        busy = true
        status = "Connecting…"
        let endpoint = discovered ?? NWEndpoint.service(name: Link.name(secret), type: Link.service, domain: "local.", interface: nil)
        let link = Link(NWConnection(to: endpoint, using: Link.parameters(secret)))
        peer = link
        link.ready = { [weak self, weak link] in
            guard let self, let link, self.peer === link else { return }
            self.connected()
            self.draft.attach(link)
        }
        if discovered != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak link] in
                guard let self, let link, self.peer === link, !self.paired else { return }
                link.ended = { _ in }
                link.close()
                self.peer = nil
                self.open(secret)
            }
        }
        let decoder = VideoDecoder()
        activeDecoder = decoder
        link.received = { [weak self, weak link] data in
            guard let self, let link, self.peer === link else { return }
            switch data.first {
            case VideoPacket.tag:
                decoder.submit(data) { [weak self] result in
                    guard let self, self.activeDecoder === decoder else { return }
                    switch result {
                    case let .success(sample):
                        self.present { $0.show(sample) }
                        #if DEBUG
                        self.probe?.frames += 1
                        #endif
                        self.send(.ack)
                    case let .failure(error):
                        self.disconnect(error.localizedDescription)
                    }
                }
            case ZoomSignal.tag: self.surface?.detail.submit(data, pad: self)
            case CursorPacket.tag: self.updateCursor(data)
            default:
                if let controls = try? JSONDecoder().decode(HostControls.self, from: data) {
                    self.mouseEnabled = controls.mouseEnabled
                    self.extended = controls.extended
                    self.desktopInk = controls.desktopInk == true
                } else if let zoom = try? JSONDecoder().decode(ZoomSignal.self, from: data) {
                    self.surface?.receiveZoom(zoom)
                } else if let signal = try? JSONDecoder().decode(AgentSignal.self, from: data) {
                    self.draft.receive(signal, recorder: self.recorder)
                } else if let offer = try? JSONDecoder().decode(CursorOffer.self, from: data) {
                    self.connectCursor(offer)
                } else {
                    self.disconnect("Incompatible stream. Update both apps and reconnect.")
                }
            }
        }
        link.ended = { [weak self] reason in
            guard let self else { return }
            if discovered != nil && !self.paired {
                self.peer = nil
                self.open(secret)
                return
            }
            self.disconnect(self.remembered ? "Mac disconnected. Tap Connect Mac to retry." : reason)
        }
        link.start()
    }
    private func connectCursor(_ offer: CursorOffer) {
        guard cursorLink == nil, offer.cursorKey.count == 20,
              offer.cursorKey.allSatisfy(Link.alphabet.contains) else { return }
        let direct = peer?.connection.currentPath?.availableInterfaces.first { $0.name.hasPrefix("awdl") }
        let endpoint = NWEndpoint.service(name: offer.service, type: Link.service, domain: "local.", interface: direct)
        let link = Link(NWConnection(to: endpoint, using: Link.parameters(offer.cursorKey, cursor: true)))
        cursorLink = link
        link.received = { [weak self, weak link] data in
            guard let self, let link, self.cursorLink === link else { return }
            #if DEBUG
            self.probe?.separate += 1
            #endif
            self.updateCursor(data)
        }
        link.ended = { [weak self] _ in self?.cursorLink = nil }
        link.start()
    }

    private func updateCursor(_ data: Data) {
        guard let packet = CursorPacket(data), packet.sequence > cursorSequence else { return }
        cursorSequence = packet.sequence
        surface?.mousePosition = packet.point
    }

    private func connected() {
        paired = true
        busy = false
        code = ""
        status = "Paired · Practice"
    }
    #if targetEnvironment(simulator)
    func display(_ image: UIImage) { present { $0.show(image) } }
    #endif

    private func present(_ draw: (Surface) -> Void) {
        let first = !live
        if first {
            live = true
            status = "Live"
            if mirroring {
                lecture = true
                tool = .pen
            }
            surface?.reset()
            count = 0
        }
        if let surface { draw(surface) }
        if first {
            #if DEBUG
            if StreamProbe.key != nil, let peer, let surface {
                probe = StreamProbe(link: peer, surface: surface)
            }
            if checkZoom, let surface {
                checkZoom = false
                surface.checkZoom()
            }
            #endif
            recorder.enteredLive()
            send(.lecture(lecture))
        }

        frameNumber += 1
        recorder.log("frame", frame: frameNumber)
    }
    #if DEBUG
    @ObservationIgnored private var probe: StreamProbe?
    @ObservationIgnored private var checkZoom = CommandLine.arguments.contains("--zoom-check")
    #endif
    func disconnect(_ reason: String? = nil) {
        #if DEBUG
        probe?.stop()
        probe = nil
        #endif
        recorder.failDesktop("Disconnected. Check the recording on Mac.")
        desktopInk = false
        draft.disconnect()
        activeDecoder = nil
        browser?.cancel()
        browser = nil
        if live { recorder.stop() }
        cursorLink?.close()
        cursorLink = nil
        cursorSequence = 0
        surface?.mousePosition = nil
        peer?.ended = { _ in }
        peer?.close()
        peer = nil
        busy = false
        paired = false
        status = "Practice"
        error = reason
        if live {
            surface?.reset()
            count = 0
            surface?.show(Practice.image)
        }
        live = false
        extended = false
        frameNumber = 0
        mouseEnabled = false
    }
    func sendZoom(_ signal: ZoomSignal) {
        if let data = try? JSONEncoder().encode(signal) { peer?.send(data) }
    }
    func detailPresented(_ id: UInt32) {
        frameNumber += 1
        recorder.log("frame", frame: frameNumber)
        sendZoom(.detailAck(id))
    }
    func send(_ edit: Change) {
        guard live, let data = try? JSONEncoder().encode(edit) else { return }
        peer?.send(data)
    }
}
struct CanvasView: UIViewRepresentable {
    var pad: Pad
    func makeUIView(context: Context) -> Surface {
        let view = Surface(pad)
        pad.surface = view
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {}
}
final class Surface: UIView, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    private let pad: Pad
    private let backdrop = UIImageView()
    private var ink = Ink()
    private var viewport = Viewport()
    private weak var pencil: UITouch?
    private var activeTool: Tool?
    private var drivingMouse = false
    private let cursor = UIView()
    let video = LiveVideo()
    let detail = ZoomPreview()
    func receiveZoom(_ signal: ZoomSignal) { detail.receive(signal, canvas: area, pad: pad) }
    private let mouse = UIImageView(image: MouseSprite.arrow())
    private var refreshClock: CADisplayLink?
    private var mouseChanged = false
    private var lastMotion = 0.0
    var mousePosition: CGPoint? {
        didSet {
            if mousePosition == nil { mouse.isHidden = true }
            else { mouseChanged = true; requestRefresh() }
        }
    }

    private func requestRefresh() {
        lastMotion = CACurrentMediaTime()
        guard refreshClock == nil else { return }
        let clock = CADisplayLink(target: self, selector: #selector(refreshContent))
        let hz = Float(window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, hz), maximum: hz, preferred: hz)
        clock.add(to: .main, forMode: .common)
        refreshClock = clock
    }
    @objc private func refreshContent(_ clock: CADisplayLink) {
        if mouseChanged {
            placeMouse()
            mouseChanged = false
        }
        if clock.timestamp - lastMotion > 0.18 {
            clock.invalidate()
            refreshClock = nil
        }
    }
    #if DEBUG
    var mouseOrigin: CGPoint? { mouse.isHidden ? nil : mouse.frame.origin }
    #endif
    private var aspect: CGFloat {
        if let aspect = video.aspect { return aspect }
        guard let size = backdrop.image?.size else { return 1 }
        return size.width / size.height
    }
    private var area: CGRect { viewport.rect(for: bounds.size, aspect: aspect) }
    private let lines = InkLayers(frame: .zero)
    private var previewGeneration = 0

    // Only the in-flight stroke is predicted locally. The returning video
    // already contains the Mac's completed marks and its native Space motion.
    private func preview(_ change: Change, ending: Bool, predicted: [Sample]) {
        switch change {
        case .start:
            previewGeneration += 1
            ink = Ink()
        case .move: break
        default:
            previewGeneration += 1
            ink = Ink()
        }
        ink.apply(change)
        lines.update(ink, predicted: predicted)
        pad.send(change)
        if ending {
            pad.send(.lift)
            let generation = previewGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) { [weak self] in
                guard let self, self.previewGeneration == generation else { return }
                self.ink = Ink()
                self.lines.update(self.ink)
            }
        }
    }

    init(_ pad: Pad) {
        self.pad = pad
        super.init(frame: .zero)
        clipsToBounds = true
        isMultipleTouchEnabled = true
        addSubview(backdrop)
        video.isUserInteractionEnabled = false
        video.isHidden = true
        addSubview(video)
        addSubview(detail.video)
        addSubview(lines)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag))
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinchZoom))
        for recognizer in [pan, pinch] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(recognizer)
        }
        #if targetEnvironment(simulator)
        if !CommandLine.arguments.contains("--finger-navigation") { pan.minimumNumberOfTouches = 2 }
        #endif
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        addInteraction(interaction)
        cursor.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        cursor.layer.cornerRadius = 9
        cursor.backgroundColor = .systemBlue
        cursor.layer.borderWidth = 2
        cursor.layer.borderColor = UIColor.white.cgColor
        cursor.isUserInteractionEnabled = false
        cursor.isHidden = true
        mouse.isHidden = true
        addSubview(mouse)
        addSubview(cursor)
        show(Practice.image)
    }
    required init?(coder: NSCoder) { nil }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer.view === self
    }
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        if !pad.mirroring && UIPencilInteraction.preferredTapAction != .ignore { pad.toggleLecture() }
    }
    func show(_ image: UIImage) {
        let old = aspect
        refreshClock?.invalidate()
        refreshClock = nil
        if video.pixels != nil { video.reset() }
        video.isHidden = true
        backdrop.isHidden = false
        backdrop.image = image
        if old != aspect { setNeedsLayout() }
    }
    func show(_ sample: CMSampleBuffer) {
        let first = video.pixels == nil
        video.show(sample)
        if first {
            backdrop.isHidden = true
            backdrop.image = nil
            video.isHidden = false
            setNeedsLayout()
            placeMouse()
        }
    }
    private func placeMouse() {
        guard let p = mousePosition, video.pixels != nil, !drivingMouse else {
            mouse.isHidden = true
            return
        }
        let rect = area
        let tip = CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
        mouse.frame.origin = CGPoint(x: tip.x - 2, y: tip.y - 2)
        mouse.isHidden = !bounds.contains(tip)
    }
    func snapshot() -> CanvasFrame? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let source: CanvasFrame.Source
        if detail.revealed, let pixels = detail.video.pixels { source = .video(pixels) }
        else if let pixels = video.pixels { source = .video(pixels) }
        else if let image = backdrop.image?.cgImage { source = .still(image) }
        else { return nil }
        let sprite = mouse.isHidden ? nil : mouse.image?.cgImage.map { MouseSprite(image: $0, frame: mouse.frame) }
        return CanvasFrame(source: source, ink: ink, size: bounds.size, area: area, uptime: ProcessInfo.processInfo.systemUptime,
                           mouse: sprite, cursor: cursor.isHidden ? nil : cursor.center, sequence: pad.live ? pad.frameNumber : nil,
                           crop: detail.revealed ? detail.video.screenRect : nil)
    }
    func reset() {
        detail.reset(pad)
        pencil = nil
        drivingMouse = false
        cursor.isHidden = true
        activeTool = nil
        ink = Ink()
        ink.visible = pad.lecture
        previewGeneration += 1
        lines.update(ink)
        pad.canUndo = false
        focus(false)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        lines.frame = bounds
        refresh()
    }
    private func refresh() {
        if video.isHidden { backdrop.frame = area }
        else {
            video.place(in: area)
            detail.update(pad, canvas: area, bounds: bounds, basePixels: video.pixelSize)
        }
        placeMouse()
        lines.position(area, ink: ink)
    }
    func focus(_ close: Bool) {
        guard pencil == nil, bounds.width > 0, bounds.height > 0 else { return }
        let fill = max(bounds.width, bounds.height * aspect) / min(bounds.width, bounds.height * aspect)
        viewport = Viewport(zoom: close ? max(fill, 1.5) : 1)
        pad.zoom = viewport.zoom
        refresh()
    }
    #if DEBUG
    func testViewport(_ value: Viewport) {
        viewport = value
        pad.zoom = viewport.zoom
        refresh()
    }
    #endif
    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let shift = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        guard pencil == nil, shift != .zero, pan.state != .cancelled else { return }
        viewport.transform(in: bounds.size, aspect: aspect, from: .zero, to: shift)
        refresh()
    }
    @objc private func pinchZoom(_ gesture: UIPinchGestureRecognizer) {
        let scale = gesture.scale
        gesture.scale = 1
        guard pencil == nil, gesture.numberOfTouches == 2, gesture.state != .cancelled else { return }
        let anchor = gesture.location(in: self)
        viewport.transform(in: bounds.size, aspect: aspect, from: anchor, to: anchor, scale: scale)
        pad.zoom = viewport.zoom
        refresh()
    }
    func edit(_ edit: Change, ending: Bool = false, predicted: [Sample] = []) {
        switch edit {
        case let .start(tool, p): pad.recorder.log("down", samples: [p], tool: tool)
        case let .move(points): pad.recorder.log(ending ? "up" : "move", samples: points, tool: ink.strokes.last?.tool)
        case .clear:
            guard pencil == nil else { return }
            pad.recorder.log("clear")
        case .undo:
            guard pencil == nil else { return }
            pad.recorder.log("undo")
        case let .erase(index): pad.recorder.log("erase", index: index)
        case let .lecture(value):
            guard pencil == nil else { return }
            pad.lecture = value
            pad.recorder.log("mode", mode: value ? "lecture" : "pointer")
        case .pointer, .ack, .lift, .cancel, .rub: return
        }
        if pad.live && pad.desktopInk {
            preview(edit, ending: ending, predicted: predicted)
            return
        }
        ink.apply(edit)
        switch edit {
        case .start, .move: lines.update(ink, lastOnly: true, predicted: predicted)
        default: lines.update(ink)
        }
        if pad.count != ink.strokes.count { pad.count = ink.strokes.count }
        if pad.canUndo != ink.canUndo { pad.canUndo = ink.canUndo }
        if case .lecture = edit { pad.send(edit) }
    }
    private func sample(_ touch: UITouch) -> Sample {
        let p = Viewport.normalized(touch.preciseLocation(in: self), in: area)
        return Sample(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)),
                      force: touch.force / max(1, touch.maximumPossibleForce), time: touch.timestamp)
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard pencil == nil else { return }
        #if targetEnvironment(simulator)
        let candidate = CommandLine.arguments.contains("--finger-navigation") ? nil : touches.first
        #else
        let candidate = touches.first { $0.type == .pencil }
        #endif
        guard let touch = candidate, area.contains(touch.location(in: self)) else { return }
        pencil = touch
        let point = sample(touch)
        activeTool = pad.lecture ? pad.tool : nil
        if let activeTool {
            if activeTool == .eraser { erase(point, event: "eraserDown") }
            else {
                edit(.start(activeTool, point.starting(activeTool, points: pad.thickness, canvasWidth: area.width)))
            }
        } else {
            drivingMouse = pad.live && pad.mouseEnabled
            pointCursor(.down, point)
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let pencil, touches.contains(pencil) else { return }
        let samples = (event?.coalescedTouches(for: pencil) ?? [pencil]).map(sample)
        if activeTool == nil { pointCursor(.drag, sample(pencil)) }
        else if activeTool == .eraser {
            for point in samples { erase(point, event: "eraserMove") }
        } else {
            let tail = pencil.type == .pencil ? (event?.predictedTouches(for: pencil) ?? []).prefix(2).map(sample) : []
            edit(.move(samples), predicted: tail)
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let pencil, touches.contains(pencil) else { return }
        if activeTool == nil { pointCursor(.up, sample(pencil)) }
        else if activeTool == .eraser { pad.recorder.log("eraserUp", samples: [sample(pencil)], tool: .eraser) }
        else { edit(.move([sample(pencil)]), ending: true) }
        activeTool = nil
        self.pencil = nil
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let pencil, touches.contains(pencil) else { return }
        self.pencil = nil
        pad.recorder.log("cancel")
        if activeTool == nil { pointCursor(.up, sample(pencil)) }
        else if activeTool != .eraser {
            if pad.desktopInk { preview(.cancel, ending: false, predicted: []) }
            else { edit(.undo) }
        }
        activeTool = nil
    }
    private func erase(_ p: Sample, event: String) {
        pad.recorder.log(event, samples: [p], tool: .eraser)
        if pad.desktopInk { pad.send(.rub(p)); return }
        if let index = ink.hit(p, in: area.size) { edit(.erase(index)) }
    }
    private func pointCursor(_ phase: MousePhase, _ p: Sample) {
        cursor.center = CGPoint(x: area.minX + p.x * area.width, y: area.minY + p.y * area.height)
        cursor.isHidden = phase == .up
        pad.recorder.log("pointer." + phase.rawValue, samples: [p], mode: drivingMouse ? "mouse" : "local")
        if drivingMouse { pad.send(.pointer(phase, p)) }
        if phase == .up { drivingMouse = false }
        placeMouse()
    }
}
