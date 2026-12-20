import AppKit

// Quartz mouse events use global top-left display coordinates. Keep the
// resulting point inside the shared display even when its origin is negative.
@MainActor final class Pointer {
    private var pressed: CGPoint?
    private var watchdog: Task<Void, Never>?
    func receive(_ phase: MousePhase, _ p: Sample, on display: CGDirectDisplayID) {
        guard CGDisplayIsActive(display) != 0, CGPreflightPostEventAccess(),
              let position = p.location(in: CGDisplayBounds(display)) else { release(); return }
        switch phase {
        case .down:
            release()
            post(.mouseMoved, position)
            post(.leftMouseDown, position)
            pressed = position
        case .drag:
            guard pressed != nil else { return }
            post(.leftMouseDragged, position)
            pressed = position
        case .up:
            guard pressed != nil else { return }
            pressed = position
            release()
            return
        }
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)); self?.release() }
            catch { return }
        }
    }
    func release() {
        watchdog?.cancel()
        watchdog = nil
        if let pressed { post(.leftMouseUp, pressed) }
        pressed = nil
    }
    private func post(_ type: CGEventType, _ at: CGPoint) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
    }
}
