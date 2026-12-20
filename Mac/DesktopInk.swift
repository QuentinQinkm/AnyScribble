import AppKit

// AppKit owns the association with a Space. Look up our own active panel
// only on input. No Space notifications, private Space IDs or key monitors.
@MainActor final class DesktopInk {
    @MainActor private final class Sheet {
        let panel: NSPanel
        var ink = Ink()
        let plane = CALayer()
        var paths = [CAShapeLayer]()

        init(_ screen: NSScreen) {
            panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.level = .floating
            panel.collectionBehavior = [.managed, .fullScreenAuxiliary, .ignoresCycle]
            panel.setFrame(screen.frame, display: false)
            let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.layer = plane
            view.wantsLayer = true
            panel.contentView = view
            panel.orderFrontRegardless()
        }

        func redraw(lastOnly: Bool = false) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            while paths.count > ink.strokes.count { paths.removeLast().removeFromSuperlayer() }
            let first = lastOnly ? max(0, ink.strokes.count - 1) : 0
            for i in first..<ink.strokes.count {
                if i == paths.count {
                    let layer = CAShapeLayer()
                    layer.fillColor = nil
                    layer.lineCap = .round
                    layer.lineJoin = .round
                    layer.contentsScale = panel.backingScaleFactor
                    plane.addSublayer(layer)
                    paths.append(layer)
                }
                let stroke = ink.strokes[i]
                paths[i].strokeColor = stroke.color
                paths[i].lineWidth = plane.bounds.width / 1600 * stroke.width
                // The AppKit backing layer uses a bottom-left origin.
                var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: plane.bounds.height)
                paths[i].path = stroke.path(in: plane.bounds).copy(using: &flip)
            }
        }
    }

    private var sheets = [Sheet]()
    private var drawing: Sheet?
    private var active: Sheet? { sheets.first { $0.panel.isOnActiveSpace } }

    // Wait for lift or cancellation so clearing never interrupts an active stroke's undo.
    private var pendingClear = Set<UUID>()
    func clearSent(_ id: UUID) {
        pendingClear.insert(id)
        finishClearing()
    }
    private func finishClearing() {
        guard drawing == nil, !pendingClear.isEmpty else { return }
        for sheet in sheets {
            for id in pendingClear { sheet.ink.clearSent(id) }
            sheet.redraw()
        }
        pendingClear.removeAll()
    }

    func receive(_ change: Change, on screen: NSScreen, take: UUID? = nil) {
        switch change {
        case .ack, .pointer: return
        case let .lecture(visible):
            for sheet in sheets { sheet.panel.alphaValue = visible ? 1 : 0 }
        case .start:
            let sheet: Sheet
            if let current = active { sheet = current }
            else { sheet = Sheet(screen); sheets.append(sheet) }
            drawing = sheet
            sheet.ink.apply(change, take: take)
            sheet.redraw(lastOnly: true)
        case .move:
            guard let drawing else { return }
            drawing.ink.apply(change)
            drawing.redraw(lastOnly: true)
        case .lift:
            drawing = nil
            finishClearing()
        case .cancel:
            drawing?.ink.apply(.undo)
            drawing?.redraw()
            drawing = nil
            finishClearing()
        case let .rub(point):
            guard let sheet = active, let index = sheet.ink.hit(point, in: screen.frame.size) else { return }
            sheet.ink.apply(.erase(index))
            sheet.redraw()
        case .erase, .clear, .undo:
            guard let sheet = active else { return }
            sheet.ink.apply(change)
            sheet.redraw()
        }
    }

    func removeAll() {
        pendingClear.removeAll()
        drawing = nil
        for sheet in sheets { sheet.panel.orderOut(nil) }
        sheets.removeAll()
    }
}
