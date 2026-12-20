import UIKit

// Completed strokes keep their paths. During a pinch only the shared
// transform changes. The predicted tail never enters Ink or the movie.
final class InkLayers: UIView {
    private let plane = CALayer()
    private var layers = [CAShapeLayer]()
    private var aspect: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        plane.anchorPoint = .zero
        plane.masksToBounds = true
        layer.addSublayer(plane)
    }
    required init?(coder: NSCoder) { nil }
    func position(_ area: CGRect, ink: Ink) {
        guard area.width > 0, area.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let next = area.width / area.height
        let changed = abs(next - aspect) > 0.0001
        aspect = next
        plane.bounds = CGRect(x: 0, y: 0, width: 1600, height: 1600 / aspect)
        plane.position = area.origin
        plane.setAffineTransform(CGAffineTransform(scaleX: area.width / 1600, y: area.width / 1600))
        if changed { update(ink) }
    }
    func update(_ ink: Ink, lastOnly: Bool = false, predicted: [Sample] = []) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        plane.isHidden = !ink.visible
        while layers.count > ink.strokes.count { layers.removeLast().removeFromSuperlayer() }
        for i in ink.strokes.indices where !lastOnly || i == ink.strokes.count - 1 {
            if i >= layers.count {
                let shape = CAShapeLayer()
                shape.fillColor = nil
                shape.lineCap = .round
                shape.lineJoin = .round
                shape.contentsScale = traitCollection.displayScale
                plane.addSublayer(shape)
                layers.append(shape)
            }
            let layer = layers[i]
            let stroke = ink.strokes[i]
            layer.lineWidth = stroke.width
            layer.strokeColor = stroke.color
            layer.path = stroke.path(in: plane.bounds, predicted: i == ink.strokes.count - 1 ? predicted : [])
        }
    }
}
