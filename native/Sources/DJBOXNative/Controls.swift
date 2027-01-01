import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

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
                Circle().fill(LinearGradient(colors: [Color(hex: "5a58a8"), Color(hex: "2c2a5c")], startPoint: .top, endPoint: .bottom))
                    .padding(size * 0.18)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                Capsule().fill(Color.white).frame(width: 2, height: size * 0.22)
                    .offset(y: -size * 0.19)
                    .rotationEffect(.degrees(-135 + norm * 270))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if dragStart == nil { dragStart = value }
                let fine = Platform.shiftPressed ? 0.2 : 1
                let span = range.upperBound - range.lowerBound
                var v = (dragStart ?? value) - Double(g.translation.height) / 160 * span * fine
                v = min(range.upperBound, max(range.lowerBound, v))
                if bipolar && abs(v - defaultValue) < span * 0.012 { v = defaultValue }
                value = v
            }.onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { value = defaultValue }
            if let label { Text(label).font(.rubik(9, .semibold)).foregroundStyle(Theme.text3) }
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
                Capsule().fill(Theme.well)
                    .overlay(Capsule().stroke(Theme.line))
                    .frame(width: vertical ? 6 : nil, height: vertical ? nil : 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if centerMark {
                    Rectangle().fill(Theme.text3).frame(width: vertical ? geo.size.width * 0.7 : 1, height: vertical ? 1 : geo.size.height * 0.7)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white)
                    .overlay(Capsule().fill(Theme.accent).frame(width: vertical ? nil : 3, height: vertical ? 3 : nil).padding(vertical ? .horizontal : .vertical, 6))
                    .frame(width: vertical ? geo.size.width : 22, height: vertical ? 22 : geo.size.height)
                    .offset(x: vertical ? 0 : n * len, y: vertical ? -n * len : 0)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if dragStart == nil { dragStart = value }
                let fine = Platform.shiftPressed ? 0.15 : 1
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
    var textOnActive: Color = Theme.night
    var fill = true
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rubik(10, .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, fill ? 4 : 10)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 22)
            .foregroundStyle(active ? textOnActive : Theme.text2)
            .background(active ? color : Theme.panel2, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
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
                        let col: Color = frac > 0.92 ? Theme.red : frac > 0.78 ? Theme.orange : Theme.green
                        ctx.fill(Path(CGRect(x: CGFloat(ch) * (colW + gap), y: y, width: colW, height: segH)), with: .color(i < lit ? col : Color.white.opacity(0.06)))
                    }
                }
            }
        }
    }
}
