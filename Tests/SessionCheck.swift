import Foundation
import Network

// Exercise the actual recent list, Mac routing and the paired transport on
// loopback. No turn is started and no microphone or screen is accessed.
@main @MainActor final class SessionCheck {
    private let agent = AgentPanel()
    private let code = Link.newCode()
    private var client: Link?
    private var server: Link?
    private var listener: NWListener?
    private var step = 0
    private var selected: AgentSession?
    private let take = UUID()

    static func main() throws {
        let first = UUID(), other = UUID()
        let rows: [ChatQueue.Object] = [
            ["id":first.uuidString,"name":" Same\n title ", "preview":"secret","cwd":"/Users/test/Project"],
            ["id":first.uuidString], ["id": other.uuidString,"name":"Same title"],
            ["id":"broken"], ["id":UUID().uuidString,"parentThreadId":first.uuidString],
            ["id":UUID().uuidString,"ephemeral":true], ["id":UUID().uuidString,"canAcceptDirectInput":false]
        ]
        let sessions = ChatQueue.sessionRows(rows)
        precondition(sessions.count == 2 && sessions[0].id != sessions[1].id)
        precondition(sessions[0].title == sessions[1].title && sessions[0].project == "Project")
        let data = try JSONEncoder().encode(sessions)
        precondition(!String(decoding:data, as:UTF8.self).contains("secret"))
        let check = SessionCheck()
        try check.run()
        RunLoop.main.run()
    }

    func run() throws {
        let params = Link.parameters(code)
        params.requiredInterfaceType = .loopback
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [self] connection in
            MainActor.assumeIsolated {
                let link = Link(connection)
                server = link
                link.ready = {
                    self.agent.attach(link)
                    self.agent.receive(.refreshSessions)
                    self.agent.receive(.chooseSession(UUID().uuidString))
                    precondition(self.agent.directory.recent.isEmpty && !self.agent.directory.refreshing)
                    self.agent.attach(link, allowRecent: true)
                }
                link.received = { self.agent.receive(try! JSONDecoder().decode(AgentSignal.self, from: $0)) }
                link.start()
            }
        }
        listener.stateUpdateHandler = { [self] state in
            MainActor.assumeIsolated {
                guard case .ready = state else { return }
                let link = Link(NWConnection(host:"127.0.0.1",port:listener.port!,using:Link.parameters(code)))
                client = link
                link.ready = { link.signal(.refreshSessions) }
                link.received = { self.check(try! JSONDecoder().decode(AgentSignal.self, from:$0)) }
                link.start()
            }
        }
        listener.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline:.now()+18) { print("Timeout", self.step); exit(2) }
    }

    private func check(_ signal: AgentSignal) {
        guard let client else { return }
        if case let .sessionMismatch(id) = signal, id == take {
            precondition(step == 2 && agent.take == nil)
            step = 3
            client.signal(.startInSession(take, selected!.id, desktop:false))
            client.signal(.stopped(take))
            client.signal(.chooseSession(nil))
            return
        }
        guard case let .sessions(list, reply) = signal, !list.refreshing else { return }
        switch step {
        case 0:
            precondition(!reply && list.issue == nil && !list.recent.isEmpty)
            if let target = agent.target {
                precondition(list.selected?.id == target.uuidString.lowercased())
                precondition(list.selected?.title != "Untitled chat")
            }
            selected = list.recent.first { $0.id != list.selected?.id }
            precondition(selected != nil)
            print("PASS", list.recent.count, "real recent chat titles, paired transport and initial destination")
            step = 1
            client.signal(.chooseSession(selected!.id))
        case 1:
            precondition(reply && list.selected == selected)
            step = 2
            client.signal(.chooseSession(UUID().uuidString))
        case 2:
            precondition(reply && list.issue != nil && list.selected == selected)
            client.signal(.startInSession(take, nil, desktop:false))
        case 3:
            guard reply else { return }
            precondition(agent.take == take && agent.stopped && list.selected == selected && list.issue != nil)
            step = 4
            client.signal(.end(take))
            client.signal(.chooseSession(nil))
        default:
            precondition(reply && list.selected == nil && agent.target == nil && agent.take == nil)
            print("PASS switch, unknown ID rejection, stale take rejection, draft lock, save only")
            exit(0)
        }
    }
}
