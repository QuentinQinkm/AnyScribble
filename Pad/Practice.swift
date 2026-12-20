import UIKit

@MainActor enum Practice {
    // A local ultrawide test target. Nothing on the Mac is captured in practice mode.
    static let image: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.6
        return UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 675), format: format).image { renderer in
            let c = renderer.cgContext
            let carbon = UIColor(white: 0.13, alpha: 1)
            let accent = UIColor(red: 0.15, green: 0.26, blue: 0.83, alpha: 1)
            func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: UIColor = UIColor(white: 0.13, alpha: 1), _ weight: UIFont.Weight = .regular) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
            }
            UIColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: 0, width: 1600, height: 675))
            label("01   /   MOTION STUDY", 60, 45, 19, accent, .bold)
            label("Card release", 60, 79, 50, carbon, .bold)
            label("Pocket Shuffle     /     Interaction design", 1150, 50, 20)
            let titles = ["01    Rest", "02    Lift", "03    Spread"]
            for i in 0..<3 {
                let x = CGFloat(i * 500 + 60)
                c.setFillColor(UIColor.black.withAlphaComponent(0.16).cgColor)
                c.fill(CGRect(x: x, y: 178, width: 475, height: 1))
                label(titles[i], x, 199, 22, carbon, .medium)
                for j in -2...2 {
                    c.saveGState()
                    c.translateBy(x: x + 232 + CGFloat(j * i * 15), y: 519)
                    c.rotate(by: CGFloat(j) * [0.017, 0.106, 0.226][i])
                    c.translateBy(x: -81, y: -200 - CGFloat(i * 8))
                    c.setShadow(offset: CGSize(width: 2, height: 6), blur: 13, color: UIColor.black.withAlphaComponent(0.19).cgColor)
                    UIColor.white.setFill()
                    UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 162, height: 226), cornerRadius: 12).fill()
                    c.setShadow(offset: .zero, blur: 0)
                    accent.setFill()
                    UIBezierPath(roundedRect: CGRect(x: 7, y: 7, width: 148, height: 212), cornerRadius: 7).fill()
                    c.clip(to: CGRect(x: 11, y: 11, width: 140, height: 204))
                    c.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
                    c.setLineWidth(1.6)
                    for k in 0..<22 {
                        let r = CGFloat(k * 6 + 10)
                        c.strokeEllipse(in: CGRect(x: 81 - r, y: 113 - r, width: 2*r, height: 2*r))
                    }
                    c.restoreGState()
                }
            }
            label("Try circling the middle card, then draw a new path for it.", 60, 604, 23, carbon, .medium)
            label("3200 × 1350 pt     /     Sample", 1252, 608, 19)
        }
    }()
}
