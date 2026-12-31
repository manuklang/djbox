import SwiftUI

/// The Kokolores logo (disc with the bird cut out), traced from the original Illustrator file.
/// Fill it with the even-odd rule: `KokoloresLogo().fill(.white, style: FillStyle(eoFill: true))`.
struct KokoloresLogo: Shape {
    /// Bounds of the disc in the source artwork.
    private static let source = CGRect(x: 7.51, y: 3.43, width: 76.7, height: 76.7)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.source.width, rect.height / Self.source.height)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - Self.source.midX) * scale, y: rect.midY + (y - Self.source.midY) * scale)
        }
        var p = Path()
        p.move(to: at(57.93, 42.87))
        p.addLine(to: at(69.97, 44.64))
        p.addLine(to: at(60.73, 49.63))
        p.closeSubpath()
        p.move(to: at(45.86, 3.43))
        p.addCurve(to: at(84.21, 41.78), control1: at(67.04, 3.43), control2: at(84.21, 20.6))
        p.addCurve(to: at(48.88, 80.01), control1: at(84.21, 61.94), control2: at(68.64, 78.47))
        p.addLine(to: at(60.7, 51.12))
        p.addLine(to: at(30.96, 39.02))
        p.addLine(to: at(47.07, 80.11))
        p.addCurve(to: at(45.86, 80.12), control1: at(46.67, 80.12), control2: at(46.27, 80.12))
        p.addCurve(to: at(11.76, 59.33), control1: at(31.01, 80.12), control2: at(18.12, 71.68))
        p.addLine(to: at(33.59, 66.91))
        p.addLine(to: at(39.86, 63.09))
        p.addLine(to: at(31.51, 41.8))
        p.addLine(to: at(10.67, 57.04))
        p.addCurve(to: at(7.51, 41.78), control1: at(8.64, 52.36), control2: at(7.51, 47.2))
        p.addCurve(to: at(45.86, 3.43), control1: at(7.51, 20.6), control2: at(24.68, 3.43))
        p.move(to: at(70.5, 44.92))
        p.addLine(to: at(70.5, 61.56))
        p.addLine(to: at(60.18, 53.71))
        p.addLine(to: at(61.26, 51.08))
        p.addLine(to: at(61.3, 50.98))
        p.addLine(to: at(61.26, 50.89))
        p.addLine(to: at(60.93, 50.09))
        p.closeSubpath()
        p.move(to: at(51.52, 28.68))
        p.addLine(to: at(60.57, 50.53))
        p.addLine(to: at(31.12, 38.54))
        p.closeSubpath()
        p.move(to: at(43.19, 8.36))
        p.addLine(to: at(71.72, 18.35))
        p.addLine(to: at(30.99, 38.05))
        p.closeSubpath()
        p.move(to: at(56.38, 26.32))
        p.addLine(to: at(70.17, 44.17))
        p.addLine(to: at(57.71, 42.33))
        p.addLine(to: at(51.96, 28.46))
        p.closeSubpath()
        return p
    }
}

/// The logo filled in one colour.
struct LogoMark: View {
    var color: Color = .white

    var body: some View {
        KokoloresLogo()
            .fill(color, style: FillStyle(eoFill: true))
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}
