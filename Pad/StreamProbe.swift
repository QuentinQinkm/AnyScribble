#if DEBUG
import UIKit

// Opt-in diagnostic for Tests/StreamProbe.swift. No display or audio capture.
// Return counts only. The key is a temporary pairing, never saved.
@MainActor final class StreamProbe {
    static let key: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--stream-probe"), i + 1 < args.count,
              args[i+1].count == 20, args[i+1].allSatisfy(Link.alphabet.contains) else { return nil }
        return args[i+1]
    }()
    private let link: Link
    private weak var surface: Surface?
    private var clock: CADisplayLink?
    private var start = CACurrentMediaTime()
    private var previous: Int?
    private var position: CGPoint?
    private var changes = 0, moves = 0, ticks = 0
    var separate = 0, frames = 0

    init(link: Link, surface: Surface) {
        self.link = link
        self.surface = surface
        let clock = CADisplayLink(target: self, selector: #selector(tick))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }
    func stop() { clock?.invalidate(); clock = nil }
    @objc private func tick() {
        guard let surface else { stop(); return }
        ticks += 1
        // Count changes to the synthetic moving bar, not wrapper identity.
        if let buffer = surface.video.currentFrame, CVPixelBufferGetWidth(buffer) == 3200,
           CVPixelBufferGetHeight(buffer) == 1350, CVPixelBufferGetPlaneCount(buffer) == 2,
           CVPixelBufferLockBaseAddress(buffer, .readOnly) == noErr {
            if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
                let row = base.advanced(by: 1320 * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
                var edge = 0
                while edge < 3200 && row.load(fromByteOffset: edge, as: UInt8.self) > 184 { edge += 1 }
                if edge != previous { changes += 1; previous = edge }
            }
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        if position != surface.mouseOrigin {
            moves += 1
            position = surface.mouseOrigin
        }
        let now = CACurrentMediaTime()
        let elapsed = now - start
        if elapsed >= 2 {
            let text = String(format: "probe decoded %.1f  displayed %.1f  cursorLink %.1f  cursorMoves %.1f  refresh %.1f",
                Double(frames)/elapsed, Double(changes)/elapsed, Double(separate)/elapsed, Double(moves)/elapsed, Double(ticks)/elapsed)
            link.send(Data(text.utf8))
            frames = 0; changes = 0; separate = 0; moves = 0; ticks = 0
            start = now
        }
    }
}
#endif

#if DEBUG
extension Surface {
    // Opt in on an authorized mirror. Only numeric measurements leave
    // this process. The separate base and crop are sampled in memory.
    func checkZoom() {
        Task { [weak self] in
            guard let self else { return }
            var report = "Zoom transition 17\n"
            var previous: LiveVideo?
            let smallPan = Viewport(center: CGPoint(x: 0.51, y: 0.5), zoom: 3)
            for view in [Viewport(zoom: 3), smallPan,
                         Viewport(center: CGPoint(x: 0.75, y: 0.25), zoom: 8), Viewport()] {
                try? await Task.sleep(for: .milliseconds(400))
                guard video.pixels != nil else { return }
                testViewport(view)
                let start = CACurrentMediaTime()
                var drift: CGFloat = 0
                var steps = 0
                var ready = 0.0
                for _ in 0..<220 {
                    try? await Task.sleep(for: .milliseconds(10))
                    if view.zoom == 1 && !detail.revealed { break }
                    let tile = detail.video
                    guard detail.revealed, let layer = tile.layer.presentation(), layer.opacity > 0 else { continue }
                    if ready == 0 { ready = CACurrentMediaTime() - start }
                    if layer.opacity < 0.999 { steps += 1 }
                    let target = tile.screenRect
                    drift = max(drift, abs(layer.frame.minX-target.minX), abs(layer.frame.minY-target.minY),
                                abs(layer.frame.maxX-target.maxX), abs(layer.frame.maxY-target.maxY))
                    if layer.opacity >= 0.999 { break }
                }
                guard let full = video.currentFrame else { return }
                let tile = detail.revealed ? detail.video.currentFrame : nil
                let visible = tile ?? full
                report += "\(view.zoom)x \(CVPixelBufferGetWidth(visible)) x \(CVPixelBufferGetHeight(visible))"
                if let tile {
                    let frame = detail.video.screenRect
                    let scale = CGFloat(CVPixelBufferGetWidth(tile)) / frame.width * video.screenRect.width / CGFloat(CVPixelBufferGetWidth(full))
                    report += String(format: " %.2fx detail, %.0f ms first visible, %d fade samples, %.3f pt max drift", scale, ready*1000, steps, drift)
                    report += previous === detail.video ? " reused" : " new"
                    previous = detail.video
                    report += Self.registration(full, video.screenRect, tile, frame)
                }
                report += "\n"
                try? report.write(to: URL.cachesDirectory.appending(path: "zoom-check.txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    // Compare luma on a sparse grid to catch shifts or a flipped source
    // rectangle. Motion between captures can increase the differences.
    private static func registration(_ base: CVPixelBuffer, _ a: CGRect, _ crop: CVPixelBuffer, _ b: CGRect) -> String {
        guard CVPixelBufferLockBaseAddress(base, .readOnly) == noErr else { return "" }
        defer { CVPixelBufferUnlockBaseAddress(base, .readOnly) }
        guard CVPixelBufferLockBaseAddress(crop, .readOnly) == noErr else { return "" }
        defer { CVPixelBufferUnlockBaseAddress(crop, .readOnly) }
        guard let f = CVPixelBufferGetBaseAddressOfPlane(base, 0),
              let c = CVPixelBufferGetBaseAddressOfPlane(crop, 0) else { return "" }
        let sx = CGFloat(CVPixelBufferGetWidth(base)) / a.width
        let sy = CGFloat(CVPixelBufferGetHeight(base)) / a.height
        let fs = CVPixelBufferGetBytesPerRowOfPlane(base, 0), cs = CVPixelBufferGetBytesPerRowOfPlane(crop, 0)
        var delta = 0, shifted = 0, count = 0
        for j in 1..<60 {
            let v = CGFloat(j) / 60
            let y = Int((b.minY + v*b.height - a.minY)*sy)
            let cy = Int(v*CGFloat(CVPixelBufferGetHeight(crop)))
            guard y >= 0, y < CVPixelBufferGetHeight(base) else { continue }
            for i in 1..<80 {
                let u = CGFloat(i) / 80
                let x = Int((b.minX + u*b.width - a.minX)*sx)
                let cx = Int(u*CGFloat(CVPixelBufferGetWidth(crop)))
                guard x >= 0, x+10 < CVPixelBufferGetWidth(base) else { continue }
                let value = Int(c.load(fromByteOffset: cy*cs+cx, as: UInt8.self))
                delta += abs(value - Int(f.load(fromByteOffset: y*fs+x, as: UInt8.self)))
                shifted += abs(value - Int(f.load(fromByteOffset: y*fs+x+10, as: UInt8.self)))
                count += 1
            }
        }
        return String(format: " luma error %.1f vs shifted %.1f", Double(delta)/Double(max(1,count)), Double(shifted)/Double(max(1,count)))
    }
}
#endif
