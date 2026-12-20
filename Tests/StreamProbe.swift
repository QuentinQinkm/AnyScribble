import AppKit
import Network
import VideoToolbox

// Test the shipping encoder, video window, TLS links, decoder, display layer
// and cursor with a generated scrolling test chart. No screen capture access.
final class Chart {
    private var pool: CVPixelBufferPool?
    private var n = 0
    private let rows: [UInt8]
    init() {
        let attrs: [CFString: Any] = [kCVPixelBufferWidthKey: 3200, kCVPixelBufferHeightKey: 1350,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        precondition(CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool) == 0)
        var pixels = [UInt8](repeating: 0, count: 6400 * 1350)
        for y in 0..<1350 {
            for x in 0..<6400 {
                let a = x % 3200
                let r = hypot(Double(a - 1600), Double(y - 675))
                let band = Int(50 * cos(r / 23)) + 75
                let grid = (a % 96 < 2 || y % 96 < 2) ? 30 : 0
                pixels[y * 6400 + x] = UInt8(band + grid + ((a &* y) % 12))
            }
        }
        rows = pixels
    }
    func picture() -> CVPixelBuffer {
        n += 1
        var value: CVPixelBuffer?
        precondition(CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &value) == noErr)
        let buffer = value!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!
        memset(chroma, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * 675)
        rows.withUnsafeBytes { bytes in
            for row in 0..<1350 {
                let shift = Int(450 + 435 * sin(Double(n) / 60 + Double(row) / 3200))
                let dst = y.advanced(by: row * stride)
                memcpy(dst, bytes.baseAddress! + row * 6400 + shift, 3200)
                if row > 1300 { memset(dst, 210, (n * 9) % 3200) }
            }
        }
        return buffer
    }
}

@main @MainActor final class ProbeHost {
    let capture = Capture()
    let chart = Chart()
    var peer: Link?
    var cursor: CursorStream?
    var listener: NWListener?
    var timer: DispatchSourceTimer?
    var frames = 0, bytes = 0, acks = 0
    var last = CACurrentMediaTime()
    var sent: [Double] = []
    var latency = [Double]()

    static func main() throws {
        guard CommandLine.arguments.count == 2 else { exit(1) }
        let host = ProbeHost()
        let key = Link.newCode()
        try key.write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
        let listener = try NWListener(using: Link.parameters(key))
        listener.service = NWListener.Service(name: Link.name(key), type: Link.service)
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated {
                guard host.peer == nil else { connection.cancel(); return }
                host.accept(connection)
            }
        }
        host.listener = listener
        listener.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now()+75) { print("Timeout"); exit(2) }
        RunLoop.main.run()
    }
    func accept(_ connection: NWConnection) {
        let link = Link(connection)
        peer = link
        link.ready = { [self] in
            print("Paired, synthetic 3200 x 1350", connection.currentPath?.availableInterfaces.map(\.name) ?? [])
            listener?.cancel()
            link.send(try! JSONEncoder().encode(HostControls(mouseEnabled: false, extended: false)))
            let pointer = CursorStream(main: link)
            cursor = pointer
            let begin = CACurrentMediaTime()
            pointer.start {
                let t = CACurrentMediaTime() - begin
                return CGPoint(x: 0.5 + 0.36 * cos(t * 2), y: 0.5 + 0.34 * sin(t * 2))
            }
            capture.frame = { [self] packet in
                frames += 1
                bytes += packet.count
                sent.append(CACurrentMediaTime())
                link.send(packet)
            }
            capture.failed = { error in print(error); exit(2) }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: capture.queue)
            self.timer = timer
            timer.schedule(deadline: .now(), repeating: .nanoseconds(16_666_667), leeway: .microseconds(250))
            timer.setEventHandler { [capture, chart] in
                let time = CMClockGetTime(CMClockGetHostTimeClock())
                capture.submit(chart.picture(), at: time)
            }
            timer.resume()
            last = begin
            DispatchQueue.main.asyncAfter(deadline: .now()+45) {
                timer.cancel()
                print("Test complete")
                exit(0)
            }
        }
        link.ended = { print("Closed", $0); exit(2) }
        link.received = { [self] data in
            if let change = try? JSONDecoder().decode(Change.self, from: data), case .ack = change {
                if !sent.isEmpty { latency.append((CACurrentMediaTime() - sent.removeFirst()) * 1000) }
                acks += 1
                capture.acknowledge()
            } else if data.starts(with: Data("probe ".utf8)) {
                let now = CACurrentMediaTime()
                let duration = now-last
                print(String(decoding: data, as: UTF8.self))
                latency.sort()
                if !latency.isEmpty {
                    print(String(format: "sent %.1f fps, ack %.1f fps, %.2f Mbps, send-to-ack median %.1f ms p95 %.1f ms",
                        Double(frames)/duration, Double(acks)/duration, Double(bytes)*8e-6/duration,
                        latency[latency.count/2], latency[latency.count*95/100]))
                }
                latency.removeAll()
                frames = 0; acks = 0; bytes = 0; last = now
                fflush(stdout)
            }
        }
        link.start()
    }
}
