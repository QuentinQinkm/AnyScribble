import AVFoundation
import Foundation
import VideoToolbox

// ScreenCaptureKit already supplies exactly the display being shared. Sample
// its latest surface independently of network credits, iPad zoom and UI refresh.
final class DesktopMovie: @unchecked Sendable {
    private let queue = DispatchQueue(label: "AnyScribble.desktopMovie", qos: .userInitiated)
    private let source: DesktopSource
    private let url: URL
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var adapter: AVAssetWriterInputPixelBufferAdaptor?
    private var voice: AVAssetWriterInput?
    private var log: FileHandle?
    private var timer: DispatchSourceTimer?
    private var zero = 0.0
    private var samples: Int64 = 0
    private var lastFrame: CVPixelBuffer?
    private var lastVideoTime = CMTime.zero
    private var ended = false
    var ready: () -> Void = {}
    var done: (Result<URL, Error>) -> Void = { _ in }

    init(id: UUID, source: DesktopSource,
         root: URL = URL.applicationSupportDirectory.appending(path: "AnyScribble/Recordings")) {
        self.source = source
        self.url = root.appending(path: "Desktop-\(id.uuidString).mov")
    }
    func start() {
        queue.async { [self] in
            do {
                guard let frame = source.current() else { throw MovieError.encode }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
                self.writer = writer
                let pixels = CVPixelBufferGetWidth(frame) * CVPixelBufferGetHeight(frame)
                let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: CVPixelBufferGetWidth(frame),
                    AVVideoHeightKey: CVPixelBufferGetHeight(frame),
                    AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true],
                    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: min(10_000_000, max(6_000_000, pixels * 2)), AVVideoMaxKeyFrameIntervalKey: 30,
                                                        AVVideoAllowFrameReorderingKey: false]
                ])
                let voice = AVAssetWriterInput(mediaType: .audio, outputSettings: VoiceFile.settings)
                adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
                for input in [video, voice] {
                    input.expectsMediaDataInRealTime = true
                    guard writer.canAdd(input) else { throw MovieError.encode }
                    writer.add(input)
                }
                self.video = video
                self.voice = voice
                let journal = url.deletingPathExtension().appendingPathExtension("jsonl")
                guard FileManager.default.createFile(atPath: journal.path, contents: nil) else { throw MovieError.encode }
                log = try FileHandle(forWritingTo: journal)
                guard writer.startWriting() else { throw writer.error ?? MovieError.encode }
                zero = CACurrentMediaTime()
                writer.startSession(atSourceTime: .zero)
                try write("start", time: 0)
                try append(frame, at: .zero)
                let clock = DispatchSource.makeTimerSource(queue: queue)
                timer = clock
                clock.schedule(deadline: .now() + .milliseconds(33), repeating: .nanoseconds(33_333_333))
                clock.setEventHandler { [weak self] in self?.tick() }
                clock.resume()
                DispatchQueue.main.async { self.ready() }
            } catch { complete(error) }
        }
    }
    private var elapsed: Double { CACurrentMediaTime() - zero }
    private func tick() {
        guard !ended else { return }
        if elapsed - Double(samples) / Double(VoiceFile.rate) > 5 { complete(MovieError.noSamples); return }
        guard video?.isReadyForMoreMediaData == true, let next = source.current(), next !== lastFrame else { return }
        do { try append(next, at: CMTime(seconds: elapsed, preferredTimescale: 60_000)) }
        catch { complete(error) }
    }
    private func append(_ frame: CVPixelBuffer, at time: CMTime) throws {
        guard adapter?.append(frame, withPresentationTime: time) == true else { throw writer?.error ?? MovieError.encode }
        lastFrame = frame
        lastVideoTime = time
    }

    // The ordered microphone stream is timestamped by sample count. Packet
    // arrival jitter must never insert gaps or change playback speed.
    func audio(_ data: Data) {
        queue.async { [self] in
            guard !ended else { return }
            do {
                guard !data.isEmpty, data.count.isMultiple(of: 2), data.count <= 65_536,
                      let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(VoiceFile.rate),
                                                 channels: 1, interleaved: true) else { throw MovieError.noSamples }
                let count = data.count / 2
                let block = try CMBlockBuffer(length: data.count)
                try data.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
                let rate = CMTimeScale(VoiceFile.rate)
                let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                    presentationTimeStamp: CMTime(value: samples, timescale: rate), decodeTimeStamp: .invalid)
                let sample = try CMSampleBuffer(dataBuffer: block, formatDescription: format.formatDescription,
                    numSamples: count, sampleTimings: [timing], sampleSizes: [2])
                guard let voice, voice.isReadyForMoreMediaData, voice.append(sample) else { throw writer?.error ?? MovieError.encode }
                samples += Int64(count)
            } catch { complete(error) }
        }
    }
    private struct Event: Encodable {
        let event: String
        let seconds: Double
        let edit: Change?
    }
    private func write(_ event: String, time: Double, edit: Change? = nil) throws {
        var data = try JSONEncoder().encode(Event(event: event, seconds: time, edit: edit))
        data.append(10)
        try log?.write(contentsOf: data)
    }
    func mark(_ edit: Change) {
        let now = CACurrentMediaTime()
        queue.async { [self] in
            guard !ended else { return }
            let name: String
            switch edit {
            case .start: name = "down"
            case .move: name = "move"
            case .lift: name = "up"
            case .cancel: name = "cancel"
            case .undo: name = "undo"
            case .clear: name = "clear"
            case .erase, .rub: name = "erase"
            case .lecture: name = "mode"
            case .pointer, .ack: return
            }
            do { try write(name, time: max(0, now - zero), edit: edit) }
            catch { complete(error) }
        }
    }
    func stop() { queue.async { self.complete(nil) } }
    private func complete(_ failure: Error?) {
        guard !ended else { return }
        ended = true
        timer?.cancel()
        timer = nil
        let end = max(elapsed, Double(samples) / Double(VoiceFile.rate))
        defer { lastFrame = nil }
        do {
            try write("stop", time: end)
            try log?.close()
            guard let writer, writer.status == .writing, lastFrame != nil else {
                throw failure ?? self.writer?.error ?? MovieError.encode
            }
            // Hold the last screen through a quiet audio tail without encoding idle frames continuously.
            if failure == nil, end - lastVideoTime.seconds > 0.05, video?.isReadyForMoreMediaData == true,
               let frame = source.current() ?? lastFrame {
                try append(frame, at: CMTime(seconds: end - 1.0 / 60, preferredTimescale: 60_000))
            }
            writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 60_000))
            video?.markAsFinished()
            voice?.markAsFinished()
            let problem = failure ?? (samples == 0 ? MovieError.noSamples : nil)
            writer.finishWriting { [self] in
                DispatchQueue.main.async {
                    if let problem { self.done(.failure(problem)) }
                    else if writer.status != .completed { self.done(.failure(writer.error ?? MovieError.encode)) }
                    else { self.done(.success(self.url)) }
                }
            }
        } catch {
            if writer?.status == .writing { writer?.cancelWriting() }
            DispatchQueue.main.async { self.done(.failure(error)) }
        }
    }

    static func media(at url: URL) async throws -> (Data, Data, [EvidenceFrame]) {
        let audio = try await VoiceFile.read(url)
        let asset = AVURLAsset(url: url)
        let frames = try await Evidence.make(movie: url)
        let times = try await Evidence.videoTimes(asset)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        do {
            let (image, _) = try await generator.image(at: times.upperBound)
            guard let canvas = Evidence.jpeg(image) else { throw MovieError.encode }
            return (audio, canvas, frames)
        } catch {
            guard let key = frames.last(where: { $0.role == .key }) else { throw error }
            return (audio, key.overview ?? key.jpeg, frames)
        }
    }
}
