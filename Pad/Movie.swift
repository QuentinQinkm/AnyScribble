import AVFoundation
import UIKit
import VideoToolbox

struct CanvasFrame {
    enum Source { case still(CGImage), video(CVPixelBuffer) }
    let source: Source
    let ink: Ink
    let size: CGSize
    let area: CGRect
    let uptime: Double
    let mouse: MouseSprite?
    let cursor: CGPoint?
    let sequence: Int?
    var crop: CGRect? = nil
}

struct JournalEntry: Encodable {
    let event: String
    let seconds: Double
    var x: Double?
    var y: Double?
    var force: Double?
    var tool: String?
    var viewport: CGRect?
    var canvas: CGSize?
    var source: String?
    var uptime: Double?
    var strokeIndex: Int?
    var mode: String?
    var frame: Int?
    var callbackGapMs: Double?
    var inputAgeMs: Double?
    var nib: Double?
}

// Audio callbacks, pixel conversion, writing and finalization all run on one serial queue.
final class Movie: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "AnyScribble.movie", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var writer: AVAssetWriter?
    private var audio: AVAssetWriterInput?
    private var video: AVAssetWriterInput?
    private var pixels: AVAssetWriterInputPixelBufferAdaptor?
    private var log: FileHandle?
    private var files = [URL]()
    private var dimensions = CGSize.zero
    private var timebase: CMClock = CMClockGetHostTimeClock()
    private var origin = CMTime.zero
    private var zero = 0.0
    private var lastVideo = CMTime.invalid
    private var lastSequence: Int?
    private var lastAudio = CMTime.invalid
    private var ended = false
    private var observers = [NSObjectProtocol]()
    var started: (Double) -> Void = { _ in }
    var done: (Result<[URL], Error>) -> Void = { _ in }

    func begin(frame: CanvasFrame, live: Bool) {
        queue.async { [self] in
            do {
                #if targetEnvironment(simulator)
                if CommandLine.arguments.contains("--test-tone") {
                    try self.startWriting(frame, live: live)
                    self.testAudio()
                    return
                }
                #endif
                guard let mic = AVCaptureDevice.default(for: .audio) else { throw MovieError.noMic }
                let input = try AVCaptureDeviceInput(device: mic)
                guard self.session.canAddInput(input) else { throw MovieError.noMic }
                self.session.addInput(input)
                guard self.session.canAddOutput(self.audioOutput) else { throw MovieError.noMic }
                self.session.addOutput(self.audioOutput)
                self.audioOutput.setSampleBufferDelegate(self, queue: self.queue)
                for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
                    let observer = NotificationCenter.default.addObserver(forName: name, object: self.session, queue: nil) { [weak self] _ in
                        self?.finish()
                    }
                    self.observers.append(observer)
                }
                self.session.startRunning()
                guard self.session.isRunning, let clock = self.session.synchronizationClock else { throw MovieError.noMic }
                self.timebase = clock
                try self.startWriting(frame, live: live)
            } catch { self.close(error) }
        }
    }

    private func startWriting(_ first: CanvasFrame, live: Bool) throws {
        let directory = URL.documentsDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let base = directory.appending(path: "Take-\(stamp)-\(UUID().uuidString.prefix(4))")
        files = [base.appendingPathExtension("mov"), base.appendingPathExtension("jsonl")]
        let writer = try AVAssetWriter(outputURL: files[0], fileType: .mov)
        self.writer = writer
        let scale = min(2, 1920 / max(first.size.width, first.size.height))
        let w = max(2, Int(first.size.width * scale / 2) * 2)
        let h = max(2, Int(first.size.height * scale / 2) * 2)
        dimensions = CGSize(width: w, height: h)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000, AVVideoMaxKeyFrameIntervalKey: 48]
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: VoiceFile.settings)
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        for input in [video, audio] {
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw MovieError.encode }
            writer.add(input)
        }
        self.audio = audio
        self.video = video
        guard FileManager.default.createFile(atPath: files[1].path, contents: nil) else { throw MovieError.encode }
        log = try FileHandle(forWritingTo: files[1])
        guard writer.startWriting() else { throw writer.error ?? MovieError.encode }
        origin = CMClockGetTime(timebase)
        zero = ProcessInfo.processInfo.systemUptime
        writer.startSession(atSourceTime: origin)
        try write(JournalEntry(event: "start", seconds: 0, viewport: first.area, canvas: first.size,
                               source: live ? "live" : "practice", uptime: zero, mode: first.ink.visible ? "lecture" : "pointer"))
        for stroke in first.ink.strokes {
            for (index, p) in stroke.points.enumerated() {
                try write(JournalEntry(event: index == 0 ? "existingStart" : "existingPoint", seconds: 0,
                                       x: p.x, y: p.y, force: p.force, tool: stroke.tool.rawValue, nib: p.nib))
            }
        }
        try render(first, at: origin)
        DispatchQueue.main.async { self.started(self.zero) }
    }

    private func write(_ entry: JournalEntry) throws {
        var line = try JSONEncoder().encode(entry)
        line.append(10)
        try log?.write(contentsOf: line)
    }
    func journal(_ entries: [JournalEntry]) {
        queue.async {
            guard !self.ended else { return }
            do { for entry in entries { try self.write(entry) } }
            catch { self.close(error) }
        }
    }

    func append(_ frame: CanvasFrame, completion: @escaping () -> Void) {
        queue.async {
            defer { DispatchQueue.main.async { completion() } }
            guard !self.ended else { return }
            let host = CMTime(seconds: frame.uptime, preferredTimescale: 1_000_000_000)
            let pts = CMSyncConvertTime(host, from: CMClockGetHostTimeClock(), to: self.timebase)
            do {
                try self.render(frame, at: pts)
                let latest = self.lastAudio.isValid ? self.lastAudio : self.origin
                if (pts - latest).seconds > 2 { self.close(MovieError.noSamples) }
            } catch { self.close(error) }
        }
    }

    private func render(_ frame: CanvasFrame, at pts: CMTime) throws {
        guard writer?.status == .writing else { throw writer?.error ?? MovieError.encode }
        guard video?.isReadyForMoreMediaData == true, !lastVideo.isValid || pts > lastVideo else { return }
        var optional: CVPixelBuffer?
        guard let pool = pixels?.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &optional) == kCVReturnSuccess,
              let buffer = optional else { throw MovieError.encode }
        try Self.draw(frame, into: buffer, dimensions: dimensions)
        guard pixels?.append(buffer, withPresentationTime: pts) == true else { throw writer?.error ?? MovieError.encode }
        lastVideo = pts
        if let sequence = frame.sequence, sequence != lastSequence {
            try write(JournalEntry(event: "movieFrame", seconds: (pts - origin).seconds, frame: sequence))
            lastSequence = sequence
        }
    }

    static func annotatedJPEG(_ frame: CanvasFrame) throws -> Data {
        let scale = min(2, 1920 / max(frame.size.width, frame.size.height))
        let width = Int(frame.size.width * scale), height = Int(frame.size.height * scale)
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs, &buffer) == noErr,
              let buffer else { throw MovieError.encode }
        try draw(frame, into: buffer, dimensions: CGSize(width: width, height: height))
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr,
              let image, let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.9) else { throw MovieError.encode }
        return data
    }
    private static func draw(_ frame: CanvasFrame, into buffer: CVPixelBuffer, dimensions: CGSize) throws {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(dimensions.width),
                                  height: Int(dimensions.height), bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmap)
        else { throw MovieError.encode }
        ctx.setFillColor(gray: 0.085, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: dimensions))
        let scale = min(dimensions.width / frame.size.width, dimensions.height / frame.size.height)
        ctx.translateBy(x: (dimensions.width - frame.size.width * scale) / 2,
                        y: (dimensions.height + frame.size.height * scale) / 2)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.clip(to: CGRect(origin: .zero, size: frame.size))
        ctx.saveGState()
        let imageRect = frame.crop ?? frame.area
        ctx.translateBy(x: imageRect.minX, y: imageRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        let image: CGImage
        switch frame.source {
        case let .still(still): image = still
        case let .video(pixels):
            var converted: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &converted) == noErr,
                  let converted else { throw MovieError.encode }
            image = converted
        }
        ctx.draw(image, in: CGRect(origin: .zero, size: imageRect.size))
        ctx.restoreGState()
        frame.ink.paint(ctx, in: frame.area)
        if let sprite = frame.mouse {
            ctx.saveGState()
            ctx.translateBy(x: sprite.frame.minX, y: sprite.frame.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(sprite.image, in: CGRect(origin: .zero, size: sprite.frame.size))
            ctx.restoreGState()
        }
        if let cursor = frame.cursor {
            let circle = CGRect(x: cursor.x - 8, y: cursor.y - 8, width: 16, height: 16)
            ctx.setFillColor(red: 0, green: 0.48, blue: 1, alpha: 1)
            ctx.fillEllipse(in: circle)
            ctx.setLineWidth(2)
            ctx.setStrokeColor(gray: 1, alpha: 1)
            ctx.strokeEllipse(in: circle)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        appendAudio(sampleBuffer)
    }
    private func appendAudio(_ sample: CMSampleBuffer) {
        guard !ended, sample.presentationTimeStamp >= origin, let audio, audio.isReadyForMoreMediaData else { return }
        if audio.append(sample) { lastAudio = sample.presentationTimeStamp }
        else { close(writer?.error ?? MovieError.encode) }
    }
    func finish() { queue.async { self.close(nil) } }
    private func close(_ failure: Error?) {
        guard !ended else { return }
        ended = true
        let end = CMClockGetTime(timebase)
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        if session.isRunning { session.stopRunning() }
        do {
            try write(JournalEntry(event: "stop", seconds: (end - origin).seconds))
            try log?.close()
            guard let writer, writer.status == .writing, lastVideo.isValid, lastAudio.isValid else {
                throw failure ?? self.writer?.error ?? MovieError.noSamples
            }
            writer.endSession(atSourceTime: end)
            audio?.markAsFinished()
            video?.markAsFinished()
            writer.finishWriting {
                DispatchQueue.main.async {
                    if writer.status == .completed { self.done(.success(self.files)) }
                    else { self.done(.failure(writer.error ?? MovieError.encode)) }
                }
            }
        } catch {
            if writer?.status == .writing { writer?.cancelWriting() }
            if !lastAudio.isValid || !lastVideo.isValid {
                for url in files { try? FileManager.default.removeItem(at: url) }
            }
            DispatchQueue.main.async { self.done(.failure(error)) }
        }
    }
}

#if targetEnvironment(simulator)
extension Movie {
    // Exercise the actual PCM conversion and muxer without accessing a microphone.
    private func testAudio() {
        guard !ended else { return }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
        pcm.frameLength = 960
        for i in 0..<960 { pcm.floatChannelData![0][i] = Float(0.15 * sin(2 * Double.pi * Double(i) / 96)) }
        let next = lastAudio.isValid ? lastAudio + CMTime(value: 960, timescale: 48000) : origin
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
                                        presentationTimeStamp: next, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                             refcon: nil, formatDescription: format.formatDescription, sampleCount: 960,
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
                             sampleSizeArray: nil, sampleBufferOut: &sample)
        if let sample {
            CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil,
                 blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
            CMSampleBufferSetDataReady(sample)
            appendAudio(sample)
        }
        queue.asyncAfter(deadline: .now() + max(0.001, (next - CMClockGetTime(timebase)).seconds + 0.02)) {
            self.testAudio()
        }
    }
}
#endif
