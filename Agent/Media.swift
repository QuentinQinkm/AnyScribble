// Stream one frame or a bounded interval of mono PCM from a user-selected local movie.
import AVFoundation
import AppKit

let args = CommandLine.arguments
let source = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let start = CMTime(seconds: Double(args[3])!, preferredTimescale: 48000)
let out = FileHandle.standardOutput
if args[2] == "frame" {
    let generator = AVAssetImageGenerator(asset: source)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1440, height: 1440)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let (image, _) = try await generator.image(at: start)
    guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { exit(1) }
    try out.write(contentsOf: jpeg)
} else {
    guard let track = try await source.loadTracks(withMediaType: .audio).first else { exit(1) }
    let duration = CMTime(seconds: Double(args[4])!, preferredTimescale: 48000)
    let reader = try AVAssetReader(asset: source)
    reader.timeRange = CMTimeRange(start: start, duration: duration)
    let audio = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
    ])
    guard reader.canAdd(audio) else { exit(1) }
    reader.add(audio)
    guard reader.startReading() else { exit(1) }
    while let sample = audio.copyNextSampleBuffer(), let buffer = sample.dataBuffer {
        var bytes = Data(count: buffer.dataLength)
        let result = bytes.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        guard result == noErr else { exit(1) }
        try out.write(contentsOf: bytes)
    }
    guard reader.status == .completed else { exit(1) }
}
