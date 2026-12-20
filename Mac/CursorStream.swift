import AppKit
import Network

@MainActor final class CursorStream {
    private let main: Link
    private var listener: NWListener?
    private var candidate: Link?
    private var fast: Link?
    private var timer: DispatchSourceTimer?
    private var last: CGPoint?
    private var resend = true
    private var sequence: UInt32 = 0

    init(main: Link) { self.main = main }

    func start(position: @escaping () -> CGPoint?) {
        // The single-use key travels only over the already paired channel.
        // Keep sending positions there if separate Bonjour discovery fails.
        let offer = CursorOffer(cursorKey: Link.newCode())
        if let listener = try? NWListener(using: Link.parameters(offer.cursorKey, cursor: true)) {
            self.listener = listener
            listener.service = NWListener.Service(name: offer.service, type: Link.service)
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                MainActor.assumeIsolated {
                    guard let self, self.listener === listener, self.candidate == nil else { connection.cancel(); return }
                    let link = Link(connection)
                    self.candidate = link
                    link.ready = { [weak self, weak link] in
                        guard let self, let link, self.candidate === link else { return }
                        self.fast = link
                        self.listener?.cancel()
                        self.listener = nil
                        self.resend = true
                    }
                    link.ended = { [weak self] _ in
                        self?.candidate = nil
                        self?.fast = nil
                        self?.resend = true
                    }
                    link.start()
                }
            }
            listener.start(queue: .main)
            if let message = try? JSONEncoder().encode(offer) { main.send(message) }
        }
        let clock = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer = clock
        clock.schedule(deadline: .now(), repeating: .nanoseconds(8_333_333), leeway: .microseconds(250))
        clock.setEventHandler { [weak self] in
            guard let self else { return }
            let p = position()
            guard p != self.last || self.resend else { return }
            self.resend = false
            self.last = p
            self.sequence &+= 1
            (self.fast ?? self.main).send(CursorPacket(sequence: self.sequence, point: p).data)
        }
        clock.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        listener?.cancel()
        listener = nil
        candidate?.close()
        fast = nil
    }
}
