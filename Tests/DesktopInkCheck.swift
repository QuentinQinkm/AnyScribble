import AppKit

// Exercise only this process's own panel. No screenshot or input permissions.
@main @MainActor struct CheckInk {
    static func main() {
        setbuf(stdout, nil)
        let app = NSApplication.shared
        let screen = NSScreen.main!
        let ink = DesktopInk()
        defer { ink.removeAll() }
        func point(_ value: Double) -> Sample { Sample(x:value, y:0.27, force:1, time:0) }
        func send(_ change: Change) { ink.receive(change, on:screen) }
        send(.start(.pen, point(0.2)))
        send(.move([point(0.4)]))
        send(.lift)
        let window = app.windows.first { $0 is NSPanel && $0.ignoresMouseEvents }!
        let plane = window.contentView!.layer!
        print("Panel",window.frame,"layer",plane.bounds,"flipped",plane.isGeometryFlipped,"active",window.isOnActiveSpace)
        precondition(window.frame == screen.frame && plane.bounds.size == screen.frame.size && !plane.isGeometryFlipped)
        let line = (plane.sublayers!.first! as! CAShapeLayer).path!.boundingBoxOfPath
        precondition(abs(line.minY - screen.frame.height * 0.73) < 0.01)
        precondition(abs(line.minX - screen.frame.width * 0.2) < 0.01)
        precondition(!window.collectionBehavior.contains(.canJoinAllSpaces) && window.isOnActiveSpace)
        func count() -> Int { plane.sublayers?.count ?? 0 }
        precondition(count() == 1)
        send(.rub(point(0.3)))
        precondition(count() == 0)
        send(.undo)
        precondition(count() == 1)
        send(.start(.marker, point(0.5)))
        send(.cancel)
        precondition(count() == 1)
        send(.lecture(false))
        precondition(window.alphaValue == 0)
        send(.lecture(true))
        send(.clear)
        precondition(count() == 0)
        send(.undo)
        precondition(count() == 1)
        let id = UUID()
        ink.receive(.start(.pen, point(0.6)), on: screen, take: id)
        send(.lift)
        ink.clearSent(UUID())
        precondition(count() == 2)
        send(.start(.marker, point(0.8)))
        ink.clearSent(id)
        precondition(count() == 3)
        send(.lift)
        precondition(count() == 2)
        precondition((plane.sublayers!.last! as! CAShapeLayer).lineWidth > 10)
        send(.undo)
        precondition(count() == 3)
        send(.undo)
        precondition(count() == 2)
        print("PASS • selective delivery cleanup, concurrent drawing and restoration")
        print("PASS • desktop sheet bounds, orientation, erase, undo, cancel, pointer and clear")
    }
}
