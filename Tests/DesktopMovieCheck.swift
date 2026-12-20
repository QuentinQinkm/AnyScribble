import AVFoundation
import Foundation

// A generated display and tone exercise the real hardware writer without
// accessing a screen, a microphone, or a chat.
@main struct DesktopMovieCheck {
    static func frame(_ brightness: UInt8) -> CVPixelBuffer {
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary
        var buffer: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 3200, 1350, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer) == noErr)
        let image = buffer!
        CVPixelBufferLockBaseAddress(image, [])
        for i in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(image, i), i == 0 ? Int32(brightness) : 128,
                   CVPixelBufferGetBytesPerRowOfPlane(image, i) * CVPixelBufferGetHeightOfPlane(image, i))
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        return image
    }

    // Reproduce an older capture with a full audio track and no new video
    // samples during the final second. The last mark also lands in that gap.
    static func checkShortVideo(_ original: URL, expected: Data) async throws {
        let movie = AVURLAsset(url: original)
        let cut = AVMutableComposition()
        for type in [AVMediaType.video, .audio] {
            let source = try await movie.loadTracks(withMediaType: type).first!
            let track = cut.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)!
            let duration = CMTime(value: type == .video ? 1 : 2, timescale: 1)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: .zero)
        }
        let url = original.deletingLastPathComponent().appending(path: "short.mov")
        let export = AVAssetExportSession(asset: cut, presetName: AVAssetExportPresetPassthrough)!
        try await export.export(to: url, as: .mov)
        let log = """
        {"event":"down","seconds":1.2}
        {"event":"up","seconds":1.5}
        {"event":"stop","seconds":2.0}
        """
        try log.write(to: url.deletingPathExtension().appendingPathExtension("jsonl"), atomically: true, encoding: .utf8)
        let asset = AVURLAsset(url: url)
        let end = try await Evidence.videoTimes(asset).upperBound.seconds
        let (audio, canvas, frames) = try await DesktopMovie.media(at: url)
        guard end < 1.2, audio.dropFirst(44) == expected, canvas.starts(with: [0xff, 0xd8]),
              frames.contains(where: { $0.role == .key && $0.time <= end }),
              !frames.contains(where: { $0.role == .after }) else { throw MovieError.encode }
        print("PASS short video, complete PCM, late keyframe, bounded neighbors")
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let corner = CGRect(x: 0.98, y: 0.97, width: 0.02, height: 0.03)
        let focus = Evidence.focus(corner)!
        precondition(focus.contains(corner) && focus.maxX <= 1 && focus.maxY <= 1)
        precondition(Evidence.focus(nil) == nil && Evidence.focus(CGRect(x: 0, y: 0, width: 1, height: 1)) == nil)
        let source = DesktopSource()
        let dark = frame(32), light = frame(200)
        for motion in [false, true] {
            source.update(dark)
            let take = DesktopMovie(id: UUID(), source: source, root: root)
            let expected = (0..<48000).map { Int16(11000 * sin(Double($0) / 9)) }.withUnsafeBytes { Data($0) }
            let file: URL = try await withCheckedThrowingContinuation { cont in
                take.done = { result in cont.resume(with: result) }
                take.ready = {
                    Task {
                        for i in 0..<40 {
                            if motion { source.update(i % 2 == 0 ? dark : light) }
                            if motion && i == 12 { take.mark(.start(.pen, Sample(x:0.2,y:0.3,force:1,time:0.6))) }
                            if motion && i == 16 { take.mark(.move([Sample(x:0.5,y:0.6,force:1,time:0.8)])) }
                            if motion && i == 20 { take.mark(.lift) }
                            take.audio(expected.subdata(in: (i*2400)..<((i+1)*2400)))
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        take.stop()
                    }
                }
                take.start()
            }
            let (wav, canvas, frames) = try await DesktopMovie.media(at: file)
            if motion {
                guard let key = frames.first(where: { $0.role == .key }),
                      let bounds = key.moment.inkBounds, bounds.minX == 0.2, bounds.maxX == 0.5,
                      abs(key.time - key.moment.at) < 0.12,
                      key.overview != nil, frames.filter({ $0.role != .key }).allSatisfy({ $0.overview == nil })
                else { throw MovieError.encode }
                try await checkShortVideo(file, expected: expected)
                print("PASS focused key, overview, pen timing and edge containment")
            }
            print("WAV",wav.count,"canvas",canvas.count,"evidence",frames.count)
            guard wav.dropFirst(44) == expected, canvas.starts(with: [0xff, 0xd8]),
                  frames.filter({ $0.role == .key }).count == (motion ? 1 : 0) else { throw MovieError.encode }
        }
        print("PASS static and changing desktops, PCM sample identity, keyframe timing, final canvas")
    }
}
