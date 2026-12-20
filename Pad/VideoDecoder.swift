import VideoToolbox
import Foundation

// A single serial worker owns the decoder. All reference frames are decoded
// in order even if the display is running slower than the stream.
final class VideoDecoder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "AnyScribble.decode", qos: .userInteractive)
    private var nextFrame = 0.0
    private var session: VTDecompressionSession?
    private var parameterSets: [Data] = []
    private var format: CMVideoFormatDescription?
    deinit { if let session { VTDecompressionSessionInvalidate(session) } }

    private func configure(_ sets: [Data]) throws {
        let description = try CMVideoFormatDescription(h264ParameterSets: sets)
        let size = description.dimensions
        guard size.width > 0, size.height > 0, size.width <= 4096, size.height <= 4096 else { throw StreamFailure.packet }
        var spec: [CFString: Any] = [:]
        #if !targetEnvironment(simulator)
        spec[kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder] = true
        #endif
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
        ]
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        try StreamFailure.check(VTDecompressionSessionCreate(allocator: nil, formatDescription: description,
            decoderSpecification: spec as CFDictionary, imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &session), "decoder startup")
        guard let session else { throw StreamFailure.packet }
        try StreamFailure.check(VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime,
            value: kCFBooleanTrue), "real-time decoding")
        parameterSets = sets
        format = description
    }

    func submit(_ packet: Data, completion: @MainActor @Sendable @escaping (Result<CMSampleBuffer, Error>) -> Void) {
        queue.async {
            let result = Result { try self.decode(packet) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func decode(_ packet: Data) throws -> CMSampleBuffer {
        let (sets, block) = try VideoPacket.unpack(packet)
        if !sets.isEmpty, sets != parameterSets { try configure(sets) }
        guard let session, let format else { throw StreamFailure.packet }
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                       decodeTimeStamp: .invalid)
        let compressed = try CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: 1,
            sampleTimings: [timing], sampleSizes: [block.dataLength])
        var decoded: CVPixelBuffer?
        var code: OSStatus = noErr
        // With no asynchronous or temporal flags, the callback completes before return.
        try StreamFailure.check(VTDecompressionSessionDecodeFrame(session, sampleBuffer: compressed,
            flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                decoded = image
                code = status
            }, "decode submission")
        try StreamFailure.check(code, "decoding")
        guard let decoded else { throw StreamFailure.packet }
        // The display layer uses the iPad host clock. Smooth small bursts on
        // a 60 Hz timeline, resetting after pauses and bounding extra delay.
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        if nextFrame < now - 0.008 { nextFrame = now + 0.013 }
        nextFrame = min(nextFrame, now + 0.022)
        let presentation = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMTime(seconds: nextFrame, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)
        nextFrame += 1.0 / 60
        return try CMSampleBuffer(imageBuffer: decoded, formatDescription: CMVideoFormatDescription(imageBuffer: decoded),
                                        sampleTiming: presentation)
    }
}
