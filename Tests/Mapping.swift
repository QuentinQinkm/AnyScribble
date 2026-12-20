import Foundation

@main struct Mapping {
    static func main() throws {
        var cases = 0
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 1024, height: 1366), CGSize(width: 750, height: 500)] {
            for zoom in [1.0, 1.5, 1.7777778, 5] {
                for center in [0.0,0.25,0.5,0.75,1] {
                    let rect = Viewport(center: CGPoint(x: center, y: center), zoom: zoom).rect(for: size, aspect: 3200/1350)
                    let shown = rect.intersection(CGRect(origin: .zero, size: size))
                    precondition(!shown.isEmpty)
                    for pixel in [CGPoint(x: shown.minX,y: shown.minY), CGPoint(x: shown.midX, y: shown.midY), CGPoint(x: shown.maxX, y: shown.maxY)] {
                        let p = Viewport.normalized(pixel, in: rect)
                        precondition(abs((p.x * 3200) * (rect.width / 3200) + rect.minX - pixel.x) < 0.00001)
                        precondition(abs((p.y * 1350) * (rect.height / 1350) + rect.minY - pixel.y) < 0.00001)
                        cases += 1
                    }
                }
            }
        }
        // A mark on a wide display follows a moving pinch, then a one-finger drag.
        let canvas = CGSize(width: 1366, height: 920)
        let aspect = 3200.0 / 1350
        var view = Viewport()
        let fit = view.rect(for: canvas, aspect: aspect)
        let start = CGPoint(x: 760, y: 430)
        let mark = Viewport.normalized(start, in: fit)
        func checkMark(at position: CGPoint) {
            let rect = view.rect(for: canvas, aspect: aspect)
            precondition(abs(rect.width / rect.height - aspect) < 0.00001)
            precondition(abs(rect.minX + mark.x * rect.width - position.x) < 0.00001)
            precondition(abs(rect.minY + mark.y * rect.height - position.y) < 0.00001)
        }
        let end = CGPoint(x: 650, y: 485)
        view.transform(in: canvas, aspect: aspect, from: start, to: end, scale: 2.5)
        checkMark(at: end)
        view.transform(in: canvas, aspect: aspect, from: .zero, to: CGPoint(x: 160, y: -45))
        checkMark(at: CGPoint(x: 810, y: 440))
        view.transform(in: canvas, aspect: aspect, from: end, to: end, scale: 10)
        precondition(view.zoom == 8)
        view.transform(in: canvas, aspect: aspect, from: .zero, to: CGPoint(x: 20000, y: -20000))
        let edgeRect = view.rect(for: canvas, aspect: aspect)
        precondition(edgeRect.minX == 0 && abs(edgeRect.maxY - canvas.height) < 0.00001)
        view.transform(in: canvas, aspect: aspect, from: end, to: end, scale: 0.05)
        precondition(view.rect(for: canvas, aspect: aspect) == fit)
        checkMark(at: start)
        var ink = Ink()
        let p = Sample(x: 0.2,y: 0.3,force: 0.7,time: 3.6)
        for edit in [Change.start(.pen, p), .move([p]), .start(.arrow, p), .undo] {
            ink.apply(try JSONDecoder().decode(Change.self, from: JSONEncoder().encode(edit)))
        }
        precondition(ink.strokes.count == 1 && ink.strokes[0].points.count == 2)
        ink.apply(.clear)
        precondition(ink.strokes.isEmpty)
        ink.apply(.undo)
        precondition(ink.strokes.count == 1)
        let size = CGSize(width: 200, height: 150)
        precondition(ink.hit(p, in: size) == 0)
        ink.apply(.erase(0))
        precondition(ink.strokes.isEmpty)
        ink.apply(.undo)
        precondition(ink.strokes.first?.points.count == 2)
        ink.apply(.lecture(false))
        precondition(!ink.visible && ink.strokes.count == 1)
        ink.apply(.lecture(true))
        let left = CGRect(x: -1366, y: -240, width: 1366, height: 786)
        let edge = Sample(x: 1, y: 1, force: 1, time: 2)
        precondition(edge.location(in: left) == CGPoint(x: -1, y: 545))
        precondition(Sample(x: -0.1, y: 1, force: 0, time: 2).location(in: left) == nil)
        for change in [Change.pointer(.down, p), .pointer(.drag, edge), .pointer(.up, edge), .erase(0), .lecture(true)] {
            let data = try JSONEncoder().encode(change)
            _ = try JSONDecoder().decode(Change.self, from: data)
        }
        print("PASS • \(cases) coordinate conversions and ink commands")
    }
}
