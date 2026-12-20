// Generate two unambiguous, randomized sketches with a spoken selector.
// This fixture only writes a local TakeReport. It never submits a chat turn.
import AppKit
import Foundation

@main struct PluginTake {
    struct Trial: Codable {
        let sketch: String
        let label: String
        let direction: String
    }

    static func sketch(_ label: String, _ other: String, right: Bool) -> Data {
        let width = 720, height = 320
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor.white.setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: height)).fill()
        for (i, text) in (right ? [other, label] : [label, other]).enumerated() {
            let rect = CGRect(x: i == 0 ? 32 : 468, y: 108, width: 220, height: 104)
            NSColor(calibratedRed: 0.08, green: 0.23, blue: 0.34, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 30),
                                                            .foregroundColor: NSColor.white]
            let size = (text as NSString).size(withAttributes: attributes)
            (text as NSString).draw(at: CGPoint(x: rect.midX-size.width/2, y: rect.midY-size.height/2),
                                    withAttributes: attributes)
        }
        let stroke = Stroke(tool: .arrow, points: [right ? 0.37 : 0.63, right ? 0.63 : 0.37].map {
            Sample(x: $0, y: 0.5, force: 1, time: 0)
        })
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.setStrokeColor(stroke.color)
        ctx.setLineWidth(6)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(stroke.path(in: CGRect(x: 0, y: 0, width: width, height: height)))
        ctx.strokePath()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 5, let id = UUID(uuidString: args[1]), ["first","second"].contains(args[3]) else { exit(2) }
        let audio = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let root = URL(fileURLWithPath: args[4], isDirectory: true)
        let labels = ["Birch", "Cedar", "Maple", "Oak", "Pine", "Willow"].shuffled()
        let firstRight = Bool.random()
        var frames = [EvidenceFrame]()
        var answers = [Trial]()
        for i in 0...1 {
            let right = i == 0 ? firstRight : !firstRight
            let start = i == 0 ? 1.0 : 6.0
            let mark = Moment(start: start, end: start + 0.5, strokes: 1, boundary: start + 1)
            let jpeg = sketch(labels[i*2], labels[i*2+1], right: right)
            frames.append(EvidenceFrame(moment: mark, role: .key, time: mark.at, jpeg: jpeg))
            answers.append(Trial(sketch: i == 0 ? "first" : "second", label: labels[i*2], direction: right ? "right" : "left"))
        }
        let report = try TakeReport(take: id, audio: audio, image: frames[1].jpeg, evidence: frames, root: root)
        try JSONEncoder().encode(answers[args[3] == "first" ? 0 : 1]).write(to: URL(fileURLWithPath: "answer.json"), options: .withoutOverwriting)
        print(report.instructions)
    }
}
