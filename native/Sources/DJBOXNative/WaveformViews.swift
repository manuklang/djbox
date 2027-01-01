import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import DJBOXCore

private func bands(_ wf: Waveform, _ b0: Int, _ b1: Int) -> (Double, Double, Double) {
    let n = wf.count
    let lo = max(0, b0), hi = min(n, max(b0 + 1, b1))
    guard lo < hi else { return (0, 0, 0) }
    var l: UInt8 = 0, m: UInt8 = 0, h: UInt8 = 0
    wf.low.withUnsafeBytes { (L: UnsafeRawBufferPointer) in
        wf.mid.withUnsafeBytes { (M: UnsafeRawBufferPointer) in
            wf.high.withUnsafeBytes { (H: UnsafeRawBufferPointer) in
                for i in lo..<hi {
                    l = max(l, L[i]); m = max(m, M[i]); h = max(h, H[i])
                }
            }
        }
    }
    return (Double(l), Double(m), Double(h))
}

/// Scrolling, zoomed 3-band waveform with beat grid, cues and loop; drag to scrub.
struct ZoomWaveform: View {
    @ObservedObject var deck: Deck
    var zoom: Double            // points per second
    var accent: Color

    @State private var dragLast: CGFloat?
    @State private var wasPlaying = false

    var body: some View {
        TimelineView(.animation) { _ in
            Canvas { ctx, size in draw(ctx, size) }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { g in
            guard deck.loaded else { return }
            if dragLast == nil { dragLast = 0; wasPlaying = deck.isPlaying; if wasPlaying { deck.pause() } }
            let dx = g.translation.width - (dragLast ?? 0)
            dragLast = g.translation.width
            deck.seek(deck.position() - Double(dx) / zoom)
        }.onEnded { _ in
            dragLast = nil
            if wasPlaying { deck.play() }
        })
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let W = size.width, H = size.height, mid = H / 2
        ctx.fill(Path(CGRect(x: 0, y: mid, width: W, height: 1)), with: .color(.white.opacity(0.05)))
        guard deck.loaded, let a = deck.analysis else {
            ctx.draw(Text(deck.loading ? "Lade & analysiere …" : "Deck \(deck.name) – Track hierher ziehen")
                .font(.rubik(12)).foregroundColor(Theme.text3), at: CGPoint(x: W / 2, y: mid))
            return
        }
        let wf = a.waveform
        let pos = deck.position()
        let t0 = pos - Double(W) / 2 / zoom
        let center = W / 2
        let x = { (t: Double) -> CGFloat in CGFloat((t - t0) * zoom) }

        if deck.loop.end > deck.loop.start {
            let ls = deck.loop.start / deck.sampleRate, le = deck.loop.end / deck.sampleRate
            ctx.fill(Path(CGRect(x: x(ls), y: 0, width: x(le) - x(ls), height: H)),
                     with: .color(deck.loop.on ? Theme.green.opacity(0.16) : .white.opacity(0.05)))
        }

        if let m = deck.autoMark {
            ctx.fill(Path(CGRect(x: x(m.from), y: 0, width: max(1, x(m.to) - x(m.from)), height: H)), with: .color(Theme.purple.opacity(0.13)))
            ctx.fill(Path(CGRect(x: x(m.swap) - 1, y: 0, width: 2, height: H)), with: .color(Theme.purple.opacity(0.9)))
        }

        // waveform columns batched per band
        let amp = (mid - 2) / 255
        var pl = Path(), pm = Path(), ph = Path()
        let step: CGFloat = 1
        var px: CGFloat = 0
        while px < W {
            let t = t0 + Double(px) / zoom
            if t >= 0 && t <= deck.duration {
                let b0 = Int(t * wf.rate)
                let b1 = Int((t + Double(step) / zoom) * wf.rate)
                let (l, m, h) = bands(wf, b0, b1)
                let hl = l * amp, hm = m * amp * 0.82, hh = h * amp * 0.6
                if hl > 0.5 { pl.addRect(CGRect(x: px, y: mid - hl, width: step, height: hl * 2)) }
                if hm > 0.5 { pm.addRect(CGRect(x: px, y: mid - hm, width: step, height: hm * 2)) }
                if hh > 0.5 { ph.addRect(CGRect(x: px, y: mid - hh, width: step, height: hh * 2)) }
            }
            px += step
        }
        ctx.fill(pl, with: .color(Theme.wfLow.opacity(0.95)))
        ctx.fill(pm, with: .color(Theme.wfMid.opacity(0.85)))
        ctx.fill(ph, with: .color(Theme.wfHigh.opacity(0.8)))
        ctx.fill(Path(CGRect(x: 0, y: 0, width: center, height: H)), with: .color(Theme.night.opacity(0.38)))

        // beat grid
        let p = a.beatPeriod
        if p > 0 {
            var k = Int(ceil((max(t0, 0) - a.firstBeat) / p))
            let tEnd = min(t0 + Double(W) / zoom, deck.duration)
            while a.firstBeat + Double(k) * p < tEnd {
                let gx = x(a.firstBeat + Double(k) * p)
                let bar = ((k % 4) + 4) % 4 == 0
                ctx.fill(Path(CGRect(x: gx, y: 0, width: bar ? 1.5 : 1, height: H)), with: .color(.white.opacity(bar ? 0.55 : 0.16)))
                k += 1
            }
        }
        // cue + hot cues
        let cx = x(deck.cuePoint)
        var tri = Path()
        tri.move(to: CGPoint(x: cx - 5, y: 0)); tri.addLine(to: CGPoint(x: cx + 5, y: 0)); tri.addLine(to: CGPoint(x: cx, y: 7)); tri.closeSubpath()
        ctx.fill(tri, with: .color(Theme.orange))
        for (i, hc) in deck.hotCues.enumerated() {
            guard let hc else { continue }
            let hx = x(hc.t)
            guard hx > -20 && hx < W + 20 else { continue }
            let c = Color(hex: hc.color)
            ctx.fill(Path(CGRect(x: hx, y: 0, width: 1, height: H)), with: .color(c))
            ctx.fill(Path(CGRect(x: hx, y: H - 13, width: 13, height: 13)), with: .color(c))
            ctx.draw(Text(String(Array("ABCDEFGH")[i])).font(.rubik(9, .semibold)).foregroundColor(Theme.night),
                     at: CGPoint(x: hx + 6.5, y: H - 6.5))
        }
        ctx.fill(Path(CGRect(x: center - 1, y: 0, width: 2, height: H)), with: .color(.white))
    }
}

/// Whole-track overview; click / drag to jump.
struct OverviewWaveform: View {
    @ObservedObject var deck: Deck
    var accent: Color

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                Canvas { ctx, size in draw(ctx, size) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                guard deck.loaded else { return }
                let n = max(0, min(1, g.location.x / geo.size.width))
                deck.seek(Double(n) * deck.duration)
            })
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let W = size.width, H = size.height
        guard deck.loaded, let a = deck.analysis, deck.duration > 0 else {
            ctx.fill(Path(CGRect(x: 0, y: H / 2, width: W, height: 1)), with: .color(.white.opacity(0.06)))
            return
        }
        let wf = a.waveform
        let n = wf.count
        let mid = H / 2, amp = (mid - 1) / 255
        var pl = Path(), pm = Path(), ph = Path()
        let cols = max(1, Int(W))
        for c in 0..<cols {
            let (l, m, h) = bands(wf, c * n / cols, (c + 1) * n / cols + 1)
            let x = CGFloat(c)
            pl.addRect(CGRect(x: x, y: mid - l * amp, width: 1, height: l * amp * 2))
            pm.addRect(CGRect(x: x, y: mid - m * amp * 0.8, width: 1, height: m * amp * 1.6))
            ph.addRect(CGRect(x: x, y: mid - h * amp * 0.55, width: 1, height: h * amp * 1.1))
        }
        ctx.fill(pl, with: .color(Theme.wfLow))
        ctx.fill(pm, with: .color(Theme.wfMid))
        ctx.fill(ph, with: .color(Theme.wfHigh))
        let px = { (t: Double) -> CGFloat in CGFloat(t / deck.duration) * W }
        let ph0 = px(deck.position())
        ctx.fill(Path(CGRect(x: 0, y: 0, width: ph0, height: H)), with: .color(Theme.night.opacity(0.55)))
        if deck.loop.end > deck.loop.start {
            let x0 = px(deck.loop.start / deck.sampleRate)
            ctx.fill(Path(CGRect(x: x0, y: 0, width: max(2, px(deck.loop.end / deck.sampleRate) - x0), height: H)),
                     with: .color(deck.loop.on ? Theme.green.opacity(0.4) : .white.opacity(0.15)))
        }
        if let m = deck.autoMark {
            ctx.fill(Path(CGRect(x: px(m.from), y: 0, width: max(2, px(m.to) - px(m.from)), height: H)), with: .color(Theme.purple.opacity(0.3)))
            ctx.fill(Path(CGRect(x: px(m.swap), y: 0, width: 1, height: H)), with: .color(Theme.purple))
        }
        ctx.fill(Path(CGRect(x: px(deck.cuePoint), y: 0, width: 1, height: H)), with: .color(Theme.orange))
        for hc in deck.hotCues {
            guard let hc else { continue }
            ctx.fill(Path(CGRect(x: px(hc.t) - 2, y: 0, width: 5, height: 4)), with: .color(Color(hex: hc.color)))
        }
        ctx.fill(Path(CGRect(x: ph0 - 1, y: 0, width: 2, height: H)), with: .color(.white))
    }
}

/// Jog wheel: inner area scratches, outer ring bends; rotating marker at 33⅓ rpm.
struct JogWheel: View {
    @ObservedObject var deck: Deck
    var accent: Color
    @State private var lastAngle: Double?
    @State private var lastTime: Double = 0
    @State private var mode = 0   // 1 scratch, 2 bend

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            TimelineView(.animation) { _ in
                Canvas { ctx, size in draw(ctx, CGSize(width: s, height: s)) }
            }
            .frame(width: s, height: s)
            .overlay(
                VStack(spacing: 0) {
                    TimelineView(.animation(minimumInterval: 0.2)) { _ in
                        Text(deck.loaded ? timeString(max(0, deck.duration - deck.position())) : "–")
                            .font(.rubik(15, .semibold)).foregroundStyle(Theme.text)
                    }
                    Text("REMAIN").font(.rubik(9, .semibold)).foregroundStyle(Theme.text3)
                }
                .frame(width: s * 0.32, height: s * 0.32)
                .background(Theme.well, in: .circle)
                .allowsHitTesting(false)
            )
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                guard deck.loaded else { return }
                let c = CGPoint(x: s / 2, y: s / 2)
                let a = atan2(Double(g.location.y - c.y), Double(g.location.x - c.x))
                let now = CACurrentMediaTime()
                if lastAngle == nil {
                    let dist = hypot(g.startLocation.x - c.x, g.startLocation.y - c.y) / (s / 2)
                    mode = dist < 0.78 ? 1 : 2
                    lastAngle = a; lastTime = now
                    if mode == 1 { deck.scratch(active: true, velocity: 0) }
                    return
                }
                var da = a - (lastAngle ?? a)
                if da > .pi { da -= 2 * .pi }
                if da < -.pi { da += 2 * .pi }
                let dt = max(0.001, now - lastTime)
                lastAngle = a; lastTime = now
                if mode == 1 {
                    deck.scratch(active: true, velocity: max(-8, min(8, da / (2 * .pi) * 1.8 / dt)))
                } else {
                    deck.setBend(max(-0.35, min(0.35, da / dt * 0.04)))
                }
            }.onEnded { _ in
                if mode == 1 { deck.scratch(active: false, velocity: 0) } else { deck.setBend(0) }
                lastAngle = nil; mode = 0
            })
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let R = size.width / 2 - 2
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let rect = CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [Color(hex: "35336e"), Color(hex: "1f1d49"), Theme.night]), center: c, startRadius: R * 0.2, endRadius: R))
        var r = R * 0.35
        while r < R * 0.76 {
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.035)), lineWidth: 1)
            r += 3
        }
        let ringR = R - 4
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - ringR, y: c.y - ringR, width: 2 * ringR, height: 2 * ringR)), with: .color(.white.opacity(0.08)), lineWidth: 4)
        guard deck.loaded, deck.duration > 0 else { return }
        let pos = deck.position()
        let ending = deck.isPlaying && deck.duration - pos < 30
        var prog = Path()
        prog.addArc(center: c, radius: ringR, startAngle: .degrees(-90), endAngle: .degrees(-90 + pos / deck.duration * 360), clockwise: false)
        ctx.stroke(prog, with: .color(ending ? Theme.red : accent), lineWidth: 4)
        let ang = pos / 1.8 * 2 * .pi - .pi / 2
        var marker = Path()
        marker.move(to: CGPoint(x: c.x + cos(ang) * R * 0.4, y: c.y + sin(ang) * R * 0.4))
        marker.addLine(to: CGPoint(x: c.x + cos(ang) * R * 0.76, y: c.y + sin(ang) * R * 0.76))
        ctx.stroke(marker, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        for hc in deck.hotCues {
            guard let hc else { continue }
            let a2 = -Double.pi / 2 + hc.t / deck.duration * 2 * .pi
            let p = CGPoint(x: c.x + cos(a2) * ringR, y: c.y + sin(a2) * ringR)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Color(hex: hc.color)))
        }
    }
}

func timeString(_ s: Double, tenths: Bool = false) -> String {
    let v = max(0, s.isFinite ? s : 0)
    let m = Int(v) / 60, sec = Int(v) % 60
    return tenths ? String(format: "%d:%02d.%d", m, sec, Int((v - floor(v)) * 10)) : String(format: "%d:%02d", m, sec)
}
