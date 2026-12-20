import AVFoundation
import Foundation

enum MovieError: LocalizedError {
    case noMic, encode, noSamples
    var errorDescription: String? {
        switch self {
        case .noMic: "The microphone is unavailable. Check your audio input and try again."
        case .encode: "Couldn't save the recording. Check free space and try again."
        case .noSamples: "No microphone samples received. Try a longer recording or check the input."
        }
    }
}

// The movie stores uncompressed mono PCM. Wrap exactly those samples in WAV
// for Codex, without uploading the movie or requesting speech recognition.
enum VoiceFile {
    enum Failure: LocalizedError {
        case tooLong
        var errorDescription: String? { "This take is too long to send. Try a take under 8 minutes." }
    }
    static let rate = 24_000
    static var settings: [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
         AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
         AVLinearPCMIsNonInterleaved: false]
    }
    static func read(_ movie: URL) async throws -> Data {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw MovieError.noSamples }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw MovieError.noSamples }
        reader.add(output)
        guard reader.startReading() else { throw MovieError.noSamples }
        var pcm = Data()
        while let sample = output.copyNextSampleBuffer() {
            // MOV can end with an empty timing marker.
            if sample.numSamples == 0 { continue }
            guard let format = sample.formatDescription?.audioStreamBasicDescription,
                  format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate == Double(rate),
                  format.mBitsPerChannel == 16, format.mChannelsPerFrame == 1,
                  format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
                  let buffer = sample.dataBuffer else { throw MovieError.noSamples }
            guard pcm.count + buffer.dataLength + 44 <= AgentSignal.maxAudio else {
                reader.cancelReading()
                throw Failure.tooLong
            }
            pcm.append(try buffer.dataBytes())
        }
        guard reader.status == .completed, !pcm.isEmpty else { throw MovieError.noSamples }
        var wav = Data("RIFF".utf8)
        func word<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { wav.append(contentsOf: $0) }
        }
        word(UInt32(pcm.count + 36))
        wav.append(Data("WAVEfmt ".utf8))
        word(UInt32(16)); word(UInt16(1)); word(UInt16(1))
        word(UInt32(rate)); word(UInt32(rate * 2)); word(UInt16(2)); word(UInt16(16))
        wav.append(Data("data".utf8))
        word(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}
