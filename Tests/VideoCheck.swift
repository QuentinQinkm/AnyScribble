import Foundation
import VideoToolbox

@main struct VideoCheck {
    static func main() throws {
        let point = CGPoint(x: 0.375, y: 1)
        let move = CursorPacket(sequence: 0x12345678, point: point).data
        guard let packet = CursorPacket(move), let decodedPoint = packet.point else { fatalError("cursor") }
        precondition(packet.sequence == 0x12345678 && abs(decodedPoint.x - point.x) < 0.00001 && decodedPoint.y == 1)
        let hide = CursorPacket(sequence: 42, point: nil).data
        precondition(CursorPacket(hide)?.sequence == 42 && CursorPacket(hide)?.point == nil)
        precondition(CursorPacket(Data(move.dropLast())) == nil && CursorPacket(Data([0,0,0,0,0])) == nil)
        print("PASS cursor position, hide and malformed packets")
        let encoder = try VideoEncoder(width: 3200, height: 1350)
        let decoder = VideoDecoder()
        let done = DispatchSemaphore(value: 0)
        let start = CFAbsoluteTimeGetCurrent()
        var bytes = 0
        var sync = 0
        for i in 0..<180 {
            var output: CVPixelBuffer?
            let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary
            precondition(CVPixelBufferCreate(nil, 3200, 1350, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs, &output) == 0)
            let buffer = output!
            CVPixelBufferLockBaseAddress(buffer, [])
            for plane in 0...1 {
                let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
                let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
                memset(base, plane == 0 ? (i % 2 == 0 ? 32 : 192) : 128, stride * CVPixelBufferGetHeightOfPlane(buffer, plane))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            try encoder.encode(buffer, at: CMTime(value: Int64(i), timescale: 60)) { result in
                do {
                    guard let data = try result.get() else { fatalError("frame dropped") }
                    bytes += data.count
                    if data[1] == 2 { sync += 1 }
                    let decoded = try decoder.decode(data)
                    let image = decoded.imageBuffer!
                    precondition(CVPixelBufferGetWidth(image) == 3200 && CVPixelBufferGetHeight(image) == 1350)
                    CVPixelBufferLockBaseAddress(image, .readOnly)
                    let y = Int(CVPixelBufferGetBaseAddressOfPlane(image, 0)!.load(as: UInt8.self))
                    CVPixelBufferUnlockBaseAddress(image, .readOnly)
                    precondition(abs(y - (i % 2 == 0 ? 32 : 192)) < 12)
                } catch { fatalError(error.localizedDescription) }
                done.signal()
            }
            precondition(done.wait(timeout: .now() + 2) == .success)
        }
        precondition(sync >= 2)
        for bad in [Data(), Data([0x56,2,0,10,1,2,3]), Data([0x56,3,0,0,0,1,2])] {
            precondition((try? VideoPacket.unpack(bad)) == nil)
        }
        print("PASS 180 hardware H264 round trips, \(sync) sync frames, \(bytes) bytes. \((CFAbsoluteTimeGetCurrent() - start) * 1000 / 180) ms/frame including pixel allocation")
    }
}
