import AppKit

@main struct ExtensionCheck {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let main = CGMainDisplayID()
        let frame = CGDisplayBounds(main)
        let initial = NSScreen.screens.count
        let extra = VirtualScreen()
        guard extra.create() else { print("Unavailable"); exit(2) }
        defer { extra.invalidate() }
        let id = extra.displayID
        for _ in 0..<40 {
            if NSScreen.screens.count > initial { break }
            try await Task.sleep(for: .milliseconds(75))
        }
        let match = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
        let active = match != nil && id != main && CGDisplayIsInMirrorSet(id) == 0 &&
                     main == CGMainDisplayID() && frame == CGDisplayBounds(main)
        print("Extended", active, "count", NSScreen.screens.count, "frame", match?.frame ?? .zero)
        extra.invalidate()
        for _ in 0..<40 {
            if NSScreen.screens.count == initial { break }
            try await Task.sleep(for: .milliseconds(75))
        }
        let restored = NSScreen.screens.count == initial && CGMainDisplayID() == main && CGDisplayBounds(main) == frame
        print("Restored",restored)
        if !active || !restored { exit(1) }
    }
}
