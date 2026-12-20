import Foundation
import CoreMedia

enum StreamFailure: LocalizedError {
    case codec(String, OSStatus)
    case packet
    var errorDescription: String? {
        switch self {
        case let .codec(step, code): return "Video \(step) failed (\(code))."
        case .packet: return "Invalid H.264 frame. Update both apps and reconnect."
        }
    }
    static func check(_ result: OSStatus, _ step: String) throws {
        if result != noErr { throw Self.codec(step, result) }
    }
}

// Each length-framed Link message contains one AVCC access unit. Sync frames
// carry the encoder's parameter sets, so no out-of-band format setup is needed.
enum VideoPacket {
    static let tag: UInt8 = 0x56
    static func pack(_ sample: CMSampleBuffer) throws -> Data {
        guard let block = sample.dataBuffer, let format = sample.formatDescription,
              block.dataLength > 0 else { throw StreamFailure.packet }
        let sync = sample.sampleAttachments.first?[.notSync] as? Bool != true
        var data = Data([tag, sync ? 2 : 0])
        if sync {
            guard format.parameterSets.count == 2 else { throw StreamFailure.packet }
            for bytes in format.parameterSets {
                guard let n = UInt16(exactly: bytes.count) else { throw StreamFailure.packet }
                withUnsafeBytes(of: n.bigEndian) { data.append(contentsOf: $0) }
                data.append(bytes)
            }
        }
        data.append(try block.dataBytes())
        return data
    }

    static func unpack(_ data: Data) throws -> (sets: [Data], block: CMBlockBuffer) {
        guard data.first == tag, data.count >= 7 else { throw StreamFailure.packet }
        let count = data[data.startIndex + 1]
        guard count == 0 || count == 2 else { throw StreamFailure.packet }
        var payload = data.dropFirst(2)
        var sets = [Data]()
        for _ in 0..<count {
            guard payload.count >= 2 else { throw StreamFailure.packet }
            let n = payload.prefix(2).reduce(0) { $0 * 256 + Int($1) }
            payload = payload.dropFirst(2)
            guard n > 0, payload.count >= n else { throw StreamFailure.packet }
            sets.append(Data(payload.prefix(n)))
            payload = payload.dropFirst(n)
        }
        guard payload.count > 4 else { throw StreamFailure.packet }
        let block = try CMBlockBuffer(length: payload.count)
        try payload.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        return (sets, block)
    }
}

struct CursorOffer: Codable {
    let cursorKey: String
    var service: String { "Pointer-" + cursorKey.prefix(4) }
}

// Sequence numbers make switching between the main and cursor links safe.
struct CursorPacket {
    static let tag: UInt8 = 0x43
    let sequence: UInt32
    let point: CGPoint?

    init(sequence: UInt32, point: CGPoint?) {
        self.sequence = sequence
        self.point = point
    }

    var data: Data {
        var data = Data([Self.tag])
        withUnsafeBytes(of: sequence.bigEndian) { data.append(contentsOf: $0) }
        if let point {
            for value in [point.x, point.y] {
                let n = UInt16((min(1, max(0, value)) * 65535).rounded())
                withUnsafeBytes(of: n.bigEndian) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    init?(_ data: Data) {
        guard data.first == Self.tag, data.count == 5 || data.count == 9 else { return nil }
        sequence = data.dropFirst().prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        func component(_ bytes: Data) -> CGFloat {
            CGFloat(bytes.reduce(0) { $0 * 256 + Int($1) }) / 65535
        }
        point = data.count == 9 ? CGPoint(x: component(data.dropFirst(5).prefix(2)), y: component(data.suffix(2))) : nil
    }
}

// Commands and video share an ordered link. The ready message identifies
// all following detail frames up to the next ready message. Only that
// generation may suspend the full view or return a detail credit.
enum ZoomSignal: Codable {
    case request(UInt32, CGRect)
    case ready(UInt32, CGRect)
    case detailAck(UInt32)
    case detailCancel(UInt32)
    case unavailable(UInt32)

    static let tag: UInt8 = 0x44
}

struct ZoomRegion {
    let source: CGRect
    let normalized: CGRect
    let width: Int
    let height: Int

    static func visible(in canvas: CGRect, bounds: CGRect) -> CGRect? {
        let overlap = canvas.intersection(bounds)
        guard canvas.width > 0, canvas.height > 0, !overlap.isEmpty else { return nil }
        let rect = CGRect(x: (overlap.minX - canvas.minX) / canvas.width,
                          y: (overlap.minY - canvas.minY) / canvas.height,
                          width: overlap.width / canvas.width, height: overlap.height / canvas.height)
        return rect.width * rect.height < 0.82 ? rect : nil
    }

    // Reserve a small border for navigation. Use spare encoder pixels
    // at high zoom, and leave most of the budget for visible text at low zoom.
    static func padded(_ visible: CGRect, basePixels: CGSize) -> CGRect {
        let w = visible.width * basePixels.width * 2
        let h = visible.height * basePixels.height * 2
        guard w > 0, h > 0 else { return visible }
        let budget = sqrt(5_529_600 / (w * h))
        let horizontal = max(1.08, min(1.28, 3200 / w, budget))
        let vertical = max(1.08, min(1.28, 2160 / h, budget))
        return visible.insetBy(dx: -visible.width * (horizontal - 1) / 2,
                               dy: -visible.height * (vertical - 1) / 2)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static func covers(_ region: CGRect, visible: CGRect) -> Bool {
        region.insetBy(dx: -1e-8, dy: -1e-8).contains(visible)
    }

    static func place(_ region: CGRect, in canvas: CGRect) -> CGRect {
        CGRect(x: canvas.minX + region.minX * canvas.width, y: canvas.minY + region.minY * canvas.height,
               width: region.width * canvas.width, height: region.height * canvas.height)
    }

    // ScreenCaptureKit takes logical display points. Round outward, then
    // return the exact normalized crop to keep ink and cursor registered.
    init?(_ visible: CGRect, display: CGSize, nativeScale: CGFloat, baseScale: CGFloat) {
        guard visible.size.width > 0, visible.size.height > 0,
              visible.minX >= 0, visible.minY >= 0, visible.maxX <= 1.00001, visible.maxY <= 1.00001,
              display.width > 0, display.height > 0 else { return nil }
        let full = CGRect(origin: .zero, size: display)
        let rect = Self.place(visible, in: full).integral.intersection(full)
        guard rect.width >= 32, rect.height >= 32 else { return nil }
        let scale = min(nativeScale, 3200 / rect.width, 2160 / rect.height,
                        sqrt(5_529_600 / (rect.width * rect.height)))
        guard scale > baseScale * 1.08 else { return nil }
        width = Int((rect.width * scale / 2).rounded()) * 2
        height = Int((rect.height * scale / 2).rounded()) * 2
        guard width >= 64, height >= 64 else { return nil }
        source = rect
        normalized = CGRect(x: rect.minX / display.width, y: rect.minY / display.height,
                            width: rect.width / display.width, height: rect.height / display.height)
    }
}
