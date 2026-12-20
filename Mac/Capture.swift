import AppKit
import ScreenCaptureKit
import VideoToolbox
import os

// One retained surface, shared by the mirror and the optional movie writer.
// The capture callback never waits for conversion or disk I/O.
final class DesktopSource: @unchecked Sendable {
    private let slot = OSAllocatedUnfairLock<CVPixelBuffer?>(uncheckedState: nil)
    func update(_ frame: CVPixelBuffer?) { slot.withLockUnchecked { $0 = frame } }
    func current() -> CVPixelBuffer? { slot.withLockUnchecked { $0 } }
}


// ScreenCaptureKit and ACKs mutate encoder state only on queue. Stream
// lifecycle and delivery callbacks are owned by the main thread.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "AnyScribble.video", qos: .userInitiated)
    let source = DesktopSource()
    private var stream: SCStream?
    private var encoder: VideoEncoder?
    private var pending = 0
    private var previewPaused = false
    @MainActor private var displayFilter: SCContentFilter?
    @MainActor private var displaySize = CGSize.zero
    @MainActor private var baseScale: CGFloat = 1
    private var latest: (CVPixelBuffer, CMTime)?
    private var stopped = false
    var frame: (Data) -> Void = { _ in }
    var failed: (String) -> Void = { _ in }

    @MainActor func start(displayID: CGDirectDisplayID) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw NSError(domain: "AnyScribble.Capture", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The selected display is unavailable. Reconnect and try again."
            ])
        }
        // Exclude the control panel only. Ink panels created later must
        // travel with their Space in both the mirror and the movie.
        let panelIDs = Set(NSApp.windows.compactMap { CGWindowID(exactly: $0.windowNumber) })
        let panels = content.windows.filter { $0.owningApplication?.processID == getpid() || panelIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: panels)
        let config = SCStreamConfiguration()
        // Preserve one pixel per desktop point on ultrawide displays. Keep
        // the existing pixel budget for taller displays.
        let scale = min(1, 3200 / Double(display.width), 2160 / Double(display.height),
                        sqrt(5_529_600 / (Double(display.width) * Double(display.height))))
        config.width = max(2, Int((Double(display.width) * scale / 2).rounded()) * 2)
        config.height = max(2, Int((Double(display.height) * scale / 2).rounded()) * 2)
        displayFilter = filter
        displaySize = CGSize(width: display.width, height: display.height)
        baseScale = scale
        try await start(filter: filter, config: config)
    }

    @MainActor func region(for visible: CGRect) -> ZoomRegion? {
        guard let displayFilter else { return nil }
        return ZoomRegion(visible, display: displaySize, nativeScale: CGFloat(displayFilter.pointPixelScale),
                          baseScale: baseScale)
    }

    @MainActor func startDetail(of primary: Capture, region: ZoomRegion) async throws {
        guard let filter = primary.displayFilter else { throw CancellationError() }
        let config = SCStreamConfiguration()
        config.sourceRect = region.source
        config.captureResolution = .best
        config.preservesAspectRatio = false
        config.width = region.width
        config.height = region.height
        try await start(filter: filter, config: config)
    }

    @MainActor private func start(filter: SCContentFilter, config: SCStreamConfiguration) async throws {
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 4
        config.showsCursor = false
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        try Task.checkCancellation()
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        self.stream = stream
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try Task.checkCancellation()
        try await stream.startCapture()
        if Task.isCancelled { stop() }
    }
    func stop() {
        stream?.stopCapture(completionHandler: nil)
        stream = nil
        queue.async {
            self.stopped = true
            self.source.update(nil)
            self.latest = nil
            self.encoder = nil
        }
    }
    // Full-display capture keeps feeding the recording even when only
    // the crop is being encoded. Resume with the newest pending surface.
    func pausePreview(_ pause: Bool) {
        queue.async {
            self.previewPaused = pause
            if !pause { self.flush() }
        }
    }
    func acknowledge() {
        queue.async {
            guard self.pending > 0 else { return }
            self.pending -= 1
            self.flush()
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              attachments.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        submit(buffer, at: sampleBuffer.presentationTimeStamp)
    }

    func submit(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard !stopped else { return }
        source.update(buffer)
        latest = (buffer, time)
        flush()
    }

    // Four credits cover encode, network and decode. Replace only unencoded
    // captures. Dropping an encoded P frame could break the rest of the GOP.
    private func flush() {
        guard !previewPaused, pending < 4, let (buffer, time) = latest, !stopped else { return }
        latest = nil
        do {
            if encoder == nil {
                encoder = try VideoEncoder(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            }
            guard let encoder else { throw StreamFailure.packet }
            pending += 1
            try encoder.encode(buffer, at: time) { [weak self] result in
                guard let self else { return }
                switch result {
                case let .success(.some(data)):
                    DispatchQueue.main.async { self.frame(data) }
                case .success(nil):
                    self.acknowledge()
                case let .failure(error):
                    DispatchQueue.main.async { self.failed(error.localizedDescription) }
                }
            }
        } catch { DispatchQueue.main.async { self.failed(error.localizedDescription) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.failed(error.localizedDescription) }
    }
}
