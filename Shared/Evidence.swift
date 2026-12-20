import AVFoundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum Evidence {
    static func jpeg(_ image: CGImage) -> Data? {
        #if os(macOS)
        NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
        #else
        UIImage(cgImage: image).jpegData(compressionQuality: 0.82)
        #endif
    }

    // A still desktop can stop producing frames before the microphone stops.
    // The track end is exclusive, so request at most its last playable tick.
    static func videoTimes(_ asset: AVAsset) async throws -> ClosedRange<CMTime> {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MovieError.encode }
        let range = try await video.load(.timeRange)
        guard range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else { throw MovieError.encode }
        let tick = CMTime(value: 1, timescale: range.duration.timescale)
        return range.start...(range.end - tick)
    }

    // Leave context around both taps and sweeping marks. Shift crops inward
    // at the display edges. Broad gestures already need the full view.
    static func focus(_ ink: CGRect?) -> CGRect? {
        guard let ink else { return nil }
        let w = min(1, max(0.28, ink.width + 0.22))
        let h = min(1, max(0.44, ink.height + 0.28))
        guard w * h < 0.6 else { return nil }
        return CGRect(x: min(1-w, max(0, ink.midX - w/2)),
                      y: min(1-h, max(0, ink.midY - h/2)), width: w, height: h)
    }

    private static func overview(_ image: CGImage) -> Data? {
        let scale = min(1, 960 / CGFloat(max(image.width, image.height)))
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage().flatMap(jpeg)
    }

    // Extract a bounded selection only after Send All. Neighbors stay local
    // on the Mac unless the agent needs to resolve an ambiguous reference.
    static func make(movie: URL) async throws -> [EvidenceFrame] {
        let moments = try Moment.read(movie.deletingPathExtension().appendingPathExtension("jsonl"))
        guard !moments.isEmpty else { return [] }
        let asset = AVURLAsset(url: movie)
        let times = try await videoTimes(asset)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // An unbounded tolerance can silently choose a sync frame seconds
        // before pen-up, even when a complete stroke exists at the target.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var frames = [EvidenceFrame]()
        for item in moments {
            let candidates: [(EvidenceFrame.Role, Double)] = [
                (.before, item.start - 0.45), (.key, item.at), (.after, item.end + 0.7)
            ]
            for (role, time) in candidates {
                let requested = CMTime(seconds: time, preferredTimescale: 60_000)
                if role != .key && (!times.contains(requested) || time >= item.boundary) { continue }
                let at = min(max(requested, times.lowerBound), times.upperBound)
                let crop = role == .key ? focus(item.inkBounds) : nil
                if let crop {
                    generator.maximumSize = CGSize(width: 704 / crop.width, height: 416 / crop.height)
                } else {
                    let side: CGFloat = role == .key ? 1200 : 720
                    generator.maximumSize = CGSize(width: side, height: side)
                }
                guard let (image, actual) = try? await generator.image(at: at) else { continue }
                let detail = crop.flatMap { area in
                    image.cropping(to: area.applying(CGAffineTransform(scaleX: CGFloat(image.width),
                                                                      y: CGFloat(image.height))).integral)
                }
                guard let data = jpeg(detail ?? image) else { continue }
                let frame = EvidenceFrame(moment: item, role: role, time: actual.seconds, jpeg: data,
                                          overview: detail == nil ? nil : overview(image))
                if frame.valid { frames.append(frame) }
            }
        }
        return frames
    }
}
