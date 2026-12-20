import Foundation

// Group pen lifts from one gesture sequence, preserving edits that occurred
// before a clear. Times are seconds since the start of the movie.
struct Moment: Codable {
    let start: Double
    var end: Double
    var strokes: Int
    var boundary: Double
    // Normalized Mac display coordinates. Practice uses a different viewport,
    // so keep its full frame when there are no desktop edit packets.
    var inkBounds: CGRect?
    var at: Double { min(end + 0.09, max(end, boundary - 0.035)) }
    static let limit = 8

    static func read(_ log: URL) throws -> [Moment] {
        struct Event: Decodable { let event: String; let seconds: Double; let edit: Change? }
        let decoder = JSONDecoder()
        var result = [Moment]()
        var down: Double?
        var bounds = CGRect.null
        func include(_ point: Sample) {
            guard (0...1).contains(point.x), (0...1).contains(point.y) else { return }
            bounds = bounds.union(CGRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        var separate = true
        var duration = 0.0
        for line in try Data(contentsOf: log).split(separator: 10) {
            let entry = try decoder.decode(Event.self, from: Data(line))
            let t = entry.seconds
            guard t.isFinite, t >= 0 else { continue }
            duration = max(duration, t)
            switch entry.event {
            case "down":
                down = t
                bounds = .null
                if case let .start(_, point) = entry.edit { include(point) }
            case "move":
                if case let .move(points) = entry.edit { points.forEach(include) }
            case "up":
                let first = min(down ?? t, t)
                down = nil
                if !separate, let last = result.last, first - last.end < 2.25, t - last.start < 6 {
                    result[result.count-1].end = t
                    result[result.count-1].strokes += 1
                } else {
                    result.append(Moment(start: first, end: t, strokes: 1, boundary: .greatestFiniteMagnitude))
                }
                if !bounds.isNull {
                    let i = result.count - 1
                    result[i].inkBounds = (result[i].inkBounds ?? .null).union(bounds)
                }
                bounds = .null
                separate = false
            case "clear", "undo", "erase", "source", "space", "cancel", "stop":
                if let last = result.last { result[result.count-1].boundary = min(last.boundary, t) }
                separate = true
                bounds = .null
                down = nil
            default: break
            }
        }
        for i in result.indices { result[i].boundary = min(result[i].boundary, duration) }
        guard result.count > limit else { return result }
        return (0..<limit).map { result[$0 * (result.count - 1) / (limit - 1)] }
    }
}

struct EvidenceFrame: Codable {
    enum Role: String, Codable { case before, key, after }
    let moment: Moment
    let role: Role
    let time: Double
    let jpeg: Data
    var overview: Data? = nil
    var valid: Bool {
        if let overview, role != .key || overview.count > 1_500_000 || !overview.starts(with: [0xff,0xd8,0xff]) { return false }
        return time.isFinite && time >= 0 && time < 600 && moment.start >= 0 && moment.end >= moment.start &&
        moment.end < 600 && moment.strokes > 0 && jpeg.count <= 1_500_000 && jpeg.starts(with: [0xff,0xd8,0xff])
    }
}
