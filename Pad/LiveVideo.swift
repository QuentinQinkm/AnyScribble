import UIKit
import AVFoundation

// Preserve the decoder's IOSurface all the way to the display layer. Only
// recording ever needs to convert a live frame into a CGImage.
final class LiveVideo: UIView {
    // The renderer has one fixed size per stream. Only its parent moves
    // with the canvas. AVFoundation never has to animate a gravity change.
    private let display = AVSampleBufferDisplayLayer()
    private(set) var screenRect = CGRect.zero
    var ready: Bool { display.isReadyForDisplay }
    var pixelSize: CGSize {
        guard let pixels else { return .zero }
        return CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.anchorPoint = .zero
        display.anchorPoint = .zero
        display.position = .zero
        display.videoGravity = .resize
        layer.addSublayer(display)
    }
    required init?(coder: NSCoder) { nil }

    func place(in rect: CGRect) {
        screenRect = rect
        guard !bounds.isEmpty, !rect.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = rect.origin
        layer.setAffineTransform(CGAffineTransform(scaleX: rect.width / bounds.width,
                                                  y: rect.height / bounds.height))
        CATransaction.commit()
    }

    private(set) var pixels: CVPixelBuffer?
    var aspect: CGFloat? {
        guard let pixels else { return nil }
        return CGFloat(CVPixelBufferGetWidth(pixels)) / CGFloat(CVPixelBufferGetHeight(pixels))
    }
    func show(_ sample: CMSampleBuffer) {
        let renderer = display.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        if pixels == nil {
            pixels = sample.imageBuffer
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bounds = CGRect(origin: .zero, size: pixelSize)
            display.bounds = bounds
            place(in: screenRect)
            renderer.enqueue(sample)
            CATransaction.commit()
        } else {
            pixels = sample.imageBuffer
            renderer.enqueue(sample)
        }
    }
    #if DEBUG
    var currentFrame: CVPixelBuffer? { display.sampleBufferRenderer.displayedPixelBuffer() }
    #endif
    func reset() {
        pixels = nil
        display.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }
}

struct MouseSprite {
    let image: CGImage
    let frame: CGRect

    @MainActor static func arrow() -> UIImage {
        let size = CGSize(width: 20, height: 26)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            let c = renderer.cgContext
            c.setLineJoin(.round)
            c.setLineWidth(1.6)
            c.setStrokeColor(UIColor.white.cgColor)
            c.setFillColor(UIColor.black.cgColor)
            c.addLines(between: [CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 21), CGPoint(x: 7, y: 16),
                                 CGPoint(x: 10.5, y: 24), CGPoint(x: 14, y: 22.5), CGPoint(x: 10.5, y: 15),
                                 CGPoint(x: 18, y: 15)])
            c.closePath()
            c.drawPath(using: .fillStroke)
        }
    }
}

// The full stream stays underneath. Never expose the edge of a tile,
// including while a second pinch interrupts the fade.
@MainActor final class ZoomPreview {
    private(set) var video = LiveVideo()
    private var requested: CGRect?
    private var generation: UInt32 = 0
    private var pending: Task<Void, Never>?
    private var decoder: VideoDecoder?
    private var sent = false
    private var placement: CGRect?
    private(set) var revealed = false

    init() { video.alpha = 0 }

    func reset(_ pad: Pad) {
        pending?.cancel()
        pending = nil
        if sent { pad.sendZoom(.detailCancel(generation)) }
        sent = false
        requested = nil
        placement = nil
        decoder = nil
        revealed = false
        guard video.pixels != nil else { return }
        // Replacing the renderer also cancels the previous opacity animation.
        let next = LiveVideo()
        next.alpha = 0
        video.superview?.insertSubview(next, aboveSubview: video)
        video.removeFromSuperview()
        video.reset()
        video = next
    }

    func update(_ pad: Pad, canvas: CGRect, bounds: CGRect, basePixels: CGSize) {
        guard let visible = ZoomRegion.visible(in: canvas, bounds: bounds) else {
            if requested != nil { reset(pad) }
            return
        }
        if let placement, ZoomRegion.covers(placement, visible: visible), let requested {
            // Once the crop has Retina detail, a closer pinch within it
            // cannot benefit from throwing those pixels away and reloading.
            let retina = video.pixelSize.width >= 1.99 * placement.width * basePixels.width
            if retina || visible.width >= requested.width * 0.72 {
                video.place(in: ZoomRegion.place(placement, in: canvas))
                return
            }
        }
        guard visible != requested else { return }
        reset(pad)
        requested = visible
        generation &+= 1
        let region = ZoomRegion.padded(visible, basePixels: basePixels)
        pending = Task { [weak self, weak pad] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, let pad, pad.live else { return }
            self.sent = true
            pad.sendZoom(.request(self.generation, region))
        }
    }

    func receive(_ signal: ZoomSignal, canvas: CGRect, pad: Pad) {
        guard sent else { return }
        switch signal {
        case let .ready(id, region) where id == generation:
            guard let requested, ZoomRegion.covers(region, visible: requested),
                  ZoomRegion.covers(CGRect(x: 0, y: 0, width: 1, height: 1), visible: region)
            else { reset(pad); return }
            placement = region
            video.place(in: ZoomRegion.place(region, in: canvas))
            decoder = VideoDecoder()
        case let .unavailable(id) where id == generation:
            sent = false
            reset(pad)
        default: break
        }
    }

    private func revealWhenReady(_ pad: Pad) {
        pending = Task { [weak self, weak pad, weak video] in
            guard let video else { return }
            // A decoded frame may still be waiting on the display clock.
            // Check only during startup, including for a static desktop.
            for _ in 0..<90 {
                guard !Task.isCancelled, let self, self.video === video else { return }
                if video.ready {
                    self.revealed = true
                    let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.14
                    UIView.animate(withDuration: duration, delay: 0,
                                   options: [.allowUserInteraction, .curveEaseInOut]) {
                        video.alpha = 1
                    }
                    return
                }
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
            }
            if let self, let pad, self.video === video { self.reset(pad) }
        }
    }

    func submit(_ data: Data, pad: Pad) {
        guard let decoder else { return }
        var packet = data
        packet[packet.startIndex] = VideoPacket.tag
        decoder.submit(packet) { [weak self, weak pad] result in
            guard let self, let pad, self.decoder === decoder else { return }
            switch result {
            case let .success(sample):
                let first = self.video.pixels == nil
                self.video.show(sample)
                if first { self.revealWhenReady(pad) }
                pad.detailPresented(self.generation)
            case .failure:
                self.reset(pad)
            }
        }
    }
}
