import Foundation
import VideoToolbox

@main struct ZoomCheck {
    static func main() throws {
        let screen = CGSize(width: 3200, height: 1350)
        var checks = 0
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 1024, height: 1366),
                     CGSize(width: 700, height: 380)] {
            let bounds = CGRect(origin: .zero, size: size)
            for zoom: CGFloat in [1, 1.5, 2, 3, 4, 8] {
                for center: CGFloat in [0, 0.33, 0.5, 1] {
                    let view = Viewport(center: CGPoint(x: center, y: center), zoom: zoom)
                    let canvas = view.rect(for: size, aspect: screen.width / screen.height)
                    for tool in [Tool.pen, .marker, .arrow] {
                        var ink = Ink()
                        let p = Sample(x: 0.5, y: 0.5, force: 1, time: 3)
                        let down = Change.start(tool, p.starting(tool, points: 2, canvasWidth: canvas.width))
                        ink.apply(try JSONDecoder().decode(Change.self, from: JSONEncoder().encode(down)))
                        ink.apply(.move([p]))
                        ink.apply(.erase(0))
                        ink.apply(.undo)
                        precondition(abs(ink.strokes[0].width * canvas.width / 1600 - (tool == .marker ? 12 : 2)) < 1e-5)
                        checks += 1
                    }
                    guard let visible = ZoomRegion.visible(in: canvas, bounds: bounds) else {
                        precondition(zoom == 1)
                        continue
                    }
                    let padded = ZoomRegion.padded(visible, basePixels: screen)
                    precondition(ZoomRegion.covers(padded, visible: visible))
                    precondition(CGRect(x: 0, y: 0, width: 1, height: 1).contains(padded))
                    if zoom >= 4 && center == 0.5 {
                        let nearby = visible.offsetBy(dx: visible.width * 0.08, dy: 0)
                        let distant = visible.offsetBy(dx: visible.width * 0.20, dy: 0)
                        precondition(ZoomRegion.covers(padded, visible: nearby))
                        precondition(!ZoomRegion.covers(padded, visible: distant))
                    }
                    let crop = ZoomRegion(padded, display: screen, nativeScale: 2, baseScale: 1)!
                    let frame = ZoomRegion.place(crop.normalized, in: canvas)
                    let shown = canvas.intersection(bounds)
                    precondition(frame.insetBy(dx: -0.001, dy: -0.001).contains(shown))
                    precondition(crop.width <= 3200 && crop.height <= 2160)
                    precondition(crop.width % 2 == 0 && crop.height % 2 == 0)
                    precondition(crop.width <= Int(crop.source.width) * 2)
                    precondition(ZoomRegion(visible, display: screen, nativeScale: 1, baseScale: 1) == nil)
                    for message in [ZoomSignal.request(1, visible), .ready(1, crop.normalized), .detailAck(1), .detailCancel(1), .unavailable(1)] {
                        let data = try JSONEncoder().encode(message)
                        _ = try JSONDecoder().decode(ZoomSignal.self, from: data)
                        precondition((try? JSONDecoder().decode(Change.self, from: data)) == nil)
                    }
                }
            }
        }
        for bad in [CGRect.zero, CGRect(x: -0.5, y: 0, width: 1, height: 1),
                    CGRect(x: 0.6, y: 0.2, width: 0.6, height: 0.3)] {
            precondition(ZoomRegion(bad, display: screen, nativeScale: 2, baseScale: 1) == nil)
        }
        print("PASS", checks, "zoom-adjusted strokes, crop coverage through 8x, controls and fallback")
    }
}
