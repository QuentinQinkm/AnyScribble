import Foundation
import Network
import Security

// Length-framed messages over authenticated TLS. The cursor can use a second
// connection so large video messages never block pointer movement.
final class Link {
    static let service = "_anyscribble._tcp"
    static let alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    static func newCode() -> String {
        String((0..<20).map { _ in alphabet.randomElement()! })
    }
    static func name(_ code: String) -> String { "AnyScribble-" + code.prefix(4) }
    static func parameters(_ code: String, cursor: Bool = false) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let key = Data(code.dropFirst(4).utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("AnyScribble-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: TLS_PSK_WITH_AES_128_GCM_SHA256)!)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.disableAckStretching = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 8
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.serviceClass = cursor ? .responsiveData : .interactiveVideo
        parameters.includePeerToPeer = true
        return parameters
    }
    let connection: NWConnection
    var ready: () -> Void = {}
    var received: (Data) -> Void = { _ in }
    var ended: (String) -> Void = { _ in }
    private var closed = false
    init(_ connection: NWConnection) { self.connection = connection }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                self.readHeader()
                self.ready()
            case .failed(let error): self.close(error.localizedDescription)
            case .cancelled: self.close("Disconnected")
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            if self?.connection.state != .ready { self?.close("Check the code and local network access.") }
        }
    }
    func close(_ message: String = "Disconnected") {
        guard !closed else { return }
        closed = true
        connection.cancel()
        ended(message)
    }
    func send(_ data: Data) {
        guard !closed, !data.isEmpty, data.count <= 16_777_216 else { return }
        var packet = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        packet.append(data)
        connection.send(content: packet, completion: .contentProcessed { [weak self] error in
            if let error { self?.close(error.localizedDescription) }
        })
    }
    private func readHeader() {
        read(4) { [weak self] header in
            let size = header.reduce(0) { $0 * 256 + Int($1) }
            guard (1...16_777_216).contains(size) else { self?.close("Invalid packet"); return }
            self?.read(size) { [weak self] data in
                self?.received(data)
                self?.readHeader()
            }
        }
    }
    private func read(_ count: Int, then: @escaping (Data) -> Void) {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let data, data.count == count else { self?.close(error?.localizedDescription ?? "Disconnected"); return }
            then(data)
        }
    }
}
