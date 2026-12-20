import Foundation

// The iPad displays provider metadata and returns an opaque identifier.
// Only the Mac resolves an offered destination to an actual provider thread.
struct AgentSession: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let provider: String
    let title: String
    let project: String
    var shortID: String { String(id.suffix(8)) }
}

struct SessionDirectory: Codable, Sendable {
    var recent: [AgentSession] = []
    var selected: AgentSession?
    var refreshing = false
    var issue: String?
    var choices: [AgentSession] {
        guard let selected, !recent.contains(where: { $0.id == selected.id }) else { return recent }
        return [selected] + recent
    }
}

enum AgentSignal: Codable {
    case destination(String?) // Older peers and manual pairing
    case refreshSessions
    case sessions(SessionDirectory, choiceReply: Bool)
    case chooseSession(String?)
    case startInSession(UUID, String?, desktop: Bool)
    case sessionMismatch(UUID)
    case recording(UUID)
    case stopped(UUID)
    case end(UUID)
    case audio(UUID, Data)
    case evidence(UUID, EvidenceFrame)
    // Desktop capture uses the paired connection only. Send is a separate,
    // explicit operation after the Mac has finalized the recording.
    case desktopRecord(UUID)
    case desktopReady(UUID)
    case pcm(UUID, Data)
    case desktopStop(UUID)
    case desktopSaved(UUID)
    case desktopFailed(UUID, String)
    case desktopSend(UUID)
    case desktopRetry(UUID, String)
    case submit(UUID, Data)
    case receipt(UUID, Bool, String)

    static let maxAudio = 24_000_000
    static let chunk = 384 * 1024
}

extension Link {
    func signal(_ message: AgentSignal) {
        if let data = try? JSONEncoder().encode(message) { send(data) }
    }
}
