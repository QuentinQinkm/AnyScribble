import AVFoundation

// No screen snapshots, movie encoder, dictation or file writes on the live pad.
// The capture delegate and resampler share one serial audio queue.
final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "AnyScribble.microphone", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private var converter: AVAudioConverter?
    private var ended = false
    private var observers = [NSObjectProtocol]()
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(VoiceFile.rate),
                                       channels: 1, interleaved: true)!
    var started: () -> Void = {}
    var packet: (Data) -> Void = { _ in }
    var failed: () -> Void = {}

    func start() {
        queue.async { [self] in
            do {
                guard let mic = AVCaptureDevice.default(for: .audio) else { throw MovieError.noMic }
                let input = try AVCaptureDeviceInput(device: mic)
                guard session.canAddInput(input) else { throw MovieError.noMic }
                session.addInput(input)
                guard session.canAddOutput(output) else { throw MovieError.noMic }
                session.addOutput(output)
                output.setSampleBufferDelegate(self, queue: queue)
                for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                        self?.stop(interrupted: true)
                    })
                }
                session.startRunning()
                guard session.isRunning else { throw MovieError.noMic }
                DispatchQueue.main.async { self.started() }
            } catch { stop(interrupted: true) }
        }
    }

    func stop(interrupted: Bool = false, completion: @escaping () -> Void = {}) {
        queue.async { [self] in
            guard !ended else { return }
            ended = true
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            DispatchQueue.main.async { interrupted ? self.failed() : completion() }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !ended, sample.numSamples > 0, let description = sample.formatDescription else { return }
        let inputFormat = AVAudioFormat(cmAudioFormatDescription: description)
        let count = AVAudioFrameCount(sample.numSamples)
        guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: count) else { stop(interrupted: true); return }
        input.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count),
                                                           into: input.mutableAudioBufferList) == noErr else {
            stop(interrupted: true); return
        }
        if converter?.inputFormat != inputFormat {
            converter = AVAudioConverter(from: inputFormat, to: format)
            converter?.primeMethod = .none
        }
        let capacity = AVAudioFrameCount(ceil(Double(count) * format.sampleRate / inputFormat.sampleRate)) + 32
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            stop(interrupted: true); return
        }
        var supplied = false
        let status = converter.convert(to: result, error: nil) { _, out in
            if supplied { out.pointee = .noDataNow; return nil }
            supplied = true
            out.pointee = .haveData
            return input
        }
        guard status != .error else { stop(interrupted: true); return }
        guard result.frameLength > 0, let samples = result.int16ChannelData else { return }
        let bytes = Data(bytes: samples[0], count: Int(result.frameLength) * 2)
        DispatchQueue.main.async { self.packet(bytes) }
    }
}
