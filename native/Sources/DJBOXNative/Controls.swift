import SwiftUI
import AppKit

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

enum Theme {
    static let bg = Color(hex: "0a0c11")
    static let panel = Color(hex: "12151d")
    static let panel2 = Color(hex: "171b25")
    static let panel3 = Color(hex: "1e2330")
    static let line = Color(hex: "262c3a")
    static let line2 = Color(hex: "323a4c")
    static let text = Color(hex: "e6e9f0")
    static let text2 = Color(hex: "9aa4b8")
    static let text3 = Color(hex: "5f6a80")
    static let green = Color(hex: "3ddc84")
    static let red = Color(hex: "ff3b5c")
    static let orange = Color(hex: "ff9f1a")
    static let purple = Color(hex: "c45bff")
    static let deckColors = [Color(hex: "2ec5ff"), Color(hex: "ff8a3d")]
    static let wfLow = Color(hex: "3d63ff")
    static let wfMid = Color(hex: "ffb02e")
    static let wfHigh = Color(hex: "eaf6ff")
    static let mono = Font.system(.body, design: .monospaced)

    static func camelotColor(_ c: String) -> Color {
        let colors = ["3ee8c4", "5bf08a", "a6f04b", "e4e443", "ffc54a", "ff9a5a", "ff7a8a", "ff6fbf", "d483ff", "a493ff", "7aa6ff", "4ccff0"]
        guard let n = Int(c.dropLast()), n >= 1, n <= 12 else { return text3 }
        return Color(hex: colors[n - 1])
    }
}

/// Rotary knob: drag vertically (⇧ = fine), double-click resets.
struct Knob: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var defaultValue: Double = 0.5
    var bipolar = false
    var color: Color = Theme.deckColors[0]
    var label: String? = nil
    var size: CGFloat = 34

    @State private var dragStart: Double?

    private var norm: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(Theme.panel3, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                arc.stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(135))
                Circle().fill(LinearGradient(colors: [Color(hex: "3a4256"), Color(hex: "1b202c")], startPoint: .top, endPoint: .bottom))
                    .padding(size * 0.18)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                Capsule().fill(Color.white).frame(width: 2, height: size * 0.22)
                    .offset(y: -size * 0.19)
                    .rotationEffect(.degrees(-135 + norm * 270))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if dragStart == nil { dragStart = value }
                let fine = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1
                let span = range.upperBound - range.lowerBound
                var v = (dragStart ?? value) - Double(g.translation.height) / 160 * span * fine
                v = min(range.upperBound, max(range.lowerBound, v))
                if bipolar && abs(v - defaultValue) < span * 0.012 { v = defaultValue }
                value = v
            }.onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { value = defaultValue }
            if let label { Text(label).font(.system(size: 8, weight: .heavy)).foregroundStyle(Theme.text3) }
        }
    }

    private var arc: Path {
        let d = (defaultValue - range.lowerBound) / (range.upperBound - range.lowerBound)
        let a0 = bipolar ? min(d, norm) : 0
        let a1 = bipolar ? max(d, norm) : norm
        return Circle().trim(from: a0 * 0.75, to: a1 * 0.75).path(in: CGRect(x: 0, y: 0, width: size, height: size))
    }
}

/// Fader with a thumb; vertical or horizontal. `inverted` puts the minimum at the top.
struct Fader: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var defaultValue: Double = 0
    var vertical = true
    var inverted = false
    var centerMark = false
    var color: Color = Theme.deckColors[0]

    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let len = (vertical ? geo.size.height : geo.size.width) - 22
            let span = range.upperBound - range.lowerBound
            let n0 = (value - range.lowerBound) / span
            let n = inverted ? 1 - n0 : n0
            ZStack(alignment: vertical ? .bottom : .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: "07080c"))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line))
                    .frame(width: vertical ? 6 : nil, height: vertical ? nil : 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if centerMark {
                    Rectangle().fill(Theme.text3).frame(width: vertical ? geo.size.width * 0.7 : 1, height: vertical ? 1 : geo.size.height * 0.7)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(hex: "4a536a"), Color(hex: "2a3040")], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(hex: "5d6884")))
                    .overlay(Rectangle().fill(.white).frame(width: vertical ? nil : 2, height: vertical ? 2 : nil).padding(vertical ? .horizontal : .vertical, 3))
                    .frame(width: vertical ? geo.size.width : 22, height: vertical ? 22 : geo.size.height)
                    .offset(x: vertical ? 0 : n * len, y: vertical ? -n * len : 0)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if dragStart == nil { dragStart = value }
                let fine = NSEvent.modifierFlags.contains(.shift) ? 0.15 : 1
                var dn = Double(vertical ? -g.translation.height : g.translation.width) / Double(len) * fine
                if inverted { dn = -dn }
                value = min(range.upperBound, max(range.lowerBound, (dragStart ?? value) + dn * span))
            }.onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { value = defaultValue }
        }
    }
}

struct DJButtonStyle: ButtonStyle {
    var active = false
    var color: Color = Theme.deckColors[0]
    var textOnActive: Color = .black
    var fill = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 22)
            .foregroundStyle(active ? textOnActive : Theme.text2)
            .background(RoundedRectangle(cornerRadius: 5).fill(active ? color : Theme.panel2))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? color : Theme.line2))
            .brightness(configuration.isPressed ? 0.15 : 0)
    }
}

/// Button that reports press and release separately (CUE).
struct PressButton<Label: View>: View {
    var onPress: () -> Void
    var onRelease: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var pressed = false
    var body: some View {
        label()
            .scaleEffect(pressed ? 0.96 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressed { pressed = true; onPress() } }
                .onEnded { _ in pressed = false; onRelease() })
    }
}

struct Meter: View {
    var peak: () -> (Float, Float)
    var segments = 20
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            Canvas { ctx, size in
                let (l, r) = peak()
                let gap: CGFloat = 1
                let segH = (size.height - gap * CGFloat(segments - 1)) / CGFloat(segments)
                let colW = (size.width - gap) / 2
                for (ch, p) in [l, r].enumerated() {
                    let db = 20 * log10(Double(p) + 1e-9)
                    let lvl = max(0, min(1, (db + 48) / 51))
                    let lit = Int((lvl * Double(segments)).rounded())
                    for i in 0..<segments {
                        let y = size.height - CGFloat(i + 1) * segH - CGFloat(i) * gap
                        let frac = Double(i) / Double(segments)
                        let col: Color = frac > 0.92 ? Theme.red : frac > 0.78 ? Color(hex: "ffb02e") : Theme.green
                        ctx.fill(Path(CGRect(x: CGFloat(ch) * (colW + gap), y: y, width: colW, height: segH)), with: .color(i < lit ? col : Color.white.opacity(0.06)))
                    }
                }
            }
        }
    }
}
