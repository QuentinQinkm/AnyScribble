import VideoToolbox
import Foundation

final class VideoEncoder {
    private let session: VTCompressionSession
    init(width: Int, height: Int) throws {
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true
        ]
        var encoder: VTCompressionSession?
        try StreamFailure.check(VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &encoder), "hardware encoder startup")
        guard let encoder else { throw StreamFailure.packet }
        session = encoder
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 120,
            kVTCompressionPropertyKey_AverageBitRate: min(18_000_000, max(14_000_000, width * height * 5))
        ]
        try StreamFailure.check(VTSessionSetProperties(encoder, propertyDictionary: properties as CFDictionary), "encoder settings")
        // An optional hint on hardware that can trade quality for latency.
        VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality,
                             value: kCFBooleanTrue)
        try StreamFailure.check(VTCompressionSessionPrepareToEncodeFrames(encoder), "encoder preparation")
    }
    deinit { VTCompressionSessionInvalidate(session) }

    func encode(_ image: CVPixelBuffer, at time: CMTime, completion: @escaping (Result<Data?, Error>) -> Void) throws {
        try StreamFailure.check(VTCompressionSessionEncodeFrame(session, imageBuffer: image,
            presentationTimeStamp: time, duration: CMTime(value: 1, timescale: 60),
            frameProperties: nil, infoFlagsOut: nil) { status, flags, sample in
                completion(Result {
                    try StreamFailure.check(status, "encoding")
                    if flags.contains(.frameDropped) { return nil }
                    guard let sample else { throw StreamFailure.packet }
                    return try VideoPacket.pack(sample)
                })
            }, "frame submission")
    }
}
