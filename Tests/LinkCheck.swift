import Network
import Foundation

@main struct LinkCheck {
    static var server: Link?
    static var client: Link?
    static var listener: NWListener?
    static func main() throws {
        let code = Link.newCode()
        let badKey = CommandLine.arguments.contains("--wrong-code")
        let params = Link.parameters(code)
        params.requiredInterfaceType = .loopback
        let host = try NWListener(using: params)
        listener = host
        let frame = Data(repeating: 125, count: 500_000)
        host.newConnectionHandler = { connection in
            let peer = Link(connection)
            server = peer
            peer.ready = {
                precondition(!badKey)
                peer.send(frame)
            }
            peer.received = { data in
                precondition(data == Data("ink".utf8))
                print("PASS • frame received and ink returned")
                exit(0)
            }
            peer.ended = { message in
                print("Server closed",message)
                if badKey { print("PASS • mismatched code rejected"); exit(0) }
            }
            peer.start()
        }
        host.stateUpdateHandler = { state in
            if case .ready = state {
                let peer = Link(NWConnection(host: "127.0.0.1", port: host.port!, using: Link.parameters(badKey ? Link.newCode() : code)))
                client = peer
                peer.received = { data in
                    precondition(data == frame)
                    peer.send(Data("ink".utf8))
                }
                peer.ended = { message in
                    print("Client closed", message)
                    exit(badKey ? 0 : 1)
                }
                peer.start()
            }
        }
        host.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { print("timeout"); exit(2) }
        dispatchMain()
    }
}
