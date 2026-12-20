import Foundation
import CoreGraphics

enum Tool: String, Codable { case pen, arrow, marker, eraser }
struct Sample: Codable {
    var x, y, force, time: Double
    // Only pen-down includes the width, in the shared 1600-unit canvas.
    var nib: Double? = nil

    func starting(_ tool: Tool, points: CGFloat, canvasWidth: CGFloat) -> Sample {
        var start = self
        start.nib = points * (tool == .marker ? 6 : 1) * 1600 / max(1, canvasWidth)
        return start
    }
}
enum MousePhase: String, Codable { case down, drag, up }
struct HostControls: Codable {
    let mouseEnabled: Bool
    let extended: Bool
    var desktopInk: Bool? = nil
}
enum Change: Codable {
    case erase(Int)
    case lecture(Bool)
    case pointer(MousePhase, Sample)
    case start(Tool, Sample)
    case move([Sample])
    case undo, clear, ack
    case lift, cancel, rub(Sample)
}
struct Stroke {
    let tool: Tool
    var points: [Sample]
    var take: UUID? = nil
    var width: CGFloat {
        guard let value = points.first?.nib, value.isFinite else { return tool == .marker ? 25 : 4 }
        return min(160, max(0.05, value))
    }
    var color: CGColor {
        tool == .marker ? CGColor(red: 1, green: 0.86, blue: 0, alpha: 0.48)
                        : CGColor(red: 1, green: 0.18, blue: 0.25, alpha: 1)
    }
    func path(in rect: CGRect, predicted: [Sample] = []) -> CGPath {
        func point(_ s: Sample) -> CGPoint {
            CGPoint(x: rect.minX + s.x * rect.width, y: rect.minY + s.y * rect.height)
        }
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        let start = point(first), end = point(last)
        path.move(to: start)
        if tool == .arrow {
            path.addLine(to: end)
            let theta = atan2(end.y - start.y, end.x - start.x)
            let length = min(rect.width / 1600 * (points.first?.nib == nil ? 23 : width * 7), hypot(end.x - start.x, end.y - start.y) * 0.42)
            for a in [theta - 0.5, theta + 0.5] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - length * cos(a), y: end.y - length * sin(a)))
            }
        } else {
            for p in points { path.addLine(to: point(p)) }
            for p in predicted { path.addLine(to: point(p)) }
        }
        return path
    }
}
struct Ink {
    var strokes: [Stroke] = []
    var visible = true
    private enum Undo { case draw, erase(Int, Stroke), clear([Stroke]) }
    private var history: [Undo] = []
    var canUndo: Bool { !history.isEmpty }

    // Hit-test on the device that owns the current canvas.
    func hit(_ sample: Sample, in size: CGSize) -> Int? {
        let p = CGPoint(x: sample.x * size.width, y: sample.y * size.height)
        func point(_ s: Sample) -> CGPoint { CGPoint(x: s.x * size.width, y: s.y * size.height) }
        for i in strokes.indices.reversed() {
            let stroke = strokes[i]
            guard let first = stroke.points.first, let last = stroke.points.last else { continue }
            let path = CGMutablePath()
            path.move(to: point(first))
            if stroke.tool == .arrow { path.addLine(to: point(last)) }
            else { for q in stroke.points { path.addLine(to: point(q)) } }
            let radius = 12 + size.width * stroke.width / 3200
            let a = point(first)
            if hypot(p.x-a.x, p.y-a.y) < radius || path.copy(strokingWithWidth: radius*2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p) { return i }
        }
        return nil
    }

    mutating func clearSent(_ id: UUID) {
        guard strokes.contains(where: { $0.take == id }) else { return }
        history.append(.clear(strokes))
        strokes.removeAll { $0.take == id }
    }

    mutating func apply(_ edit: Change, take: UUID? = nil) {
        switch edit {
        case let .start(tool, sample):
            history.append(.draw)
            strokes.append(Stroke(tool: tool, points: [sample], take: take))
        case let .move(samples):
            if !strokes.isEmpty { strokes[strokes.count - 1].points += samples }
        case let .erase(index):
            guard strokes.indices.contains(index) else { return }
            history.append(.erase(index, strokes.remove(at: index)))
        case .clear:
            if !strokes.isEmpty { history.append(.clear(strokes)); strokes.removeAll() }
        case .undo:
            switch history.popLast() {
            case .draw: _ = strokes.popLast()
            case let .erase(index, stroke): strokes.insert(stroke, at: index)
            case let .clear(previous): strokes = previous
            case nil: break
            }
        case let .lecture(value): visible = value
        case .pointer, .ack, .lift, .cancel, .rub: break
        }
    }

    func paint(_ ctx: CGContext, in rect: CGRect) {
        guard visible else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let unit = rect.width / 1600
        for stroke in strokes {
            ctx.setStrokeColor(stroke.color)
            ctx.setLineWidth(unit * stroke.width)
            ctx.addPath(stroke.path(in: rect))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

// Screen and Pencil samples use the same top-left origin, independent of Retina scale.
struct Viewport {
    var center = CGPoint(x: 0.5, y: 0.5)
    var zoom: CGFloat = 1

    // Keep the same desktop point under a finger as it moves or the scale changes.
    mutating func transform(in size: CGSize, aspect: CGFloat, from start: CGPoint, to end: CGPoint, scale: CGFloat = 1) {
        guard size.width > 0, size.height > 0 else { return }
        let anchor = Self.normalized(start, in: rect(for: size, aspect: aspect))
        zoom = min(8, max(1, zoom * scale))
        let scaled = rect(for: size, aspect: aspect)
        center = CGPoint(x: anchor.x + (size.width / 2 - end.x) / scaled.width,
                         y: anchor.y + (size.height / 2 - end.y) / scaled.height)
        // Store the actual center after clamping so reversing at an edge responds immediately.
        center = Self.normalized(CGPoint(x: size.width / 2, y: size.height / 2), in: rect(for: size, aspect: aspect))
    }

    func rect(for area: CGSize, aspect: CGFloat) -> CGRect {
        let width = min(area.width, area.height * aspect) * zoom
        let height = width / aspect
        func origin(_ length: CGFloat, _ space: CGFloat, _ focus: CGFloat) -> CGFloat {
            if length <= space { return (space - length) / 2 }
            return min(0, max(space - length, space / 2 - focus * length))
        }
        return CGRect(x: origin(width, area.width, center.x), y: origin(height, area.height, center.y),
                      width: width, height: height)
    }
    static func normalized(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
    }
}

extension Sample {
    func location(in bounds: CGRect) -> CGPoint? {
        guard (0...1).contains(x), (0...1).contains(y), bounds.width >= 1, bounds.height >= 1 else { return nil }
        return CGPoint(x: bounds.minX + x * (bounds.width - 1), y: bounds.minY + y * (bounds.height - 1))
    }
}
