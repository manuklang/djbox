import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import DJBOXCore

struct DeckView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var deck: Deck
    @State private var padMode = 0  // 0 hot cue, 1 loop, 2 jump
    @State private var dropTarget = false

    var accent: Color { Theme.deckColors[deck.index] }

    var body: some View {
        VStack(spacing: 6) {
            header
            OverviewWaveform(deck: deck, accent: accent)
                .frame(height: 40)
                .background(Theme.well)
                .clipShape(.rect(cornerRadius: 10))
            timeBar
            HStack(alignment: .center, spacing: 8) {
                transport.frame(width: 66)
                JogWheel(deck: deck, accent: accent).frame(minWidth: 110, maxWidth: 170, maxHeight: 170)
                performance
                tempo.frame(width: 46)
            }
            .frame(maxHeight: .infinity)
            fxRow
        }
        .padding(12)
        .background(Theme.panel, in: .rect(cornerRadius: 18))
        .overlay { if dropTarget { RoundedRectangle(cornerRadius: 18).stroke(accent, style: StrokeStyle(lineWidth: 2, dash: [6])) } }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first, let t = model.track(id) else { return false }
            model.loadTrack(t, deck: deck.index)
            return true
        } isTargeted: { dropTarget = $0 }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(deck.name).font(.rubik(16, .semibold)).foregroundStyle(Theme.night)
                .frame(width: 32, height: 32).background(accent, in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(deck.loading ? "Lade & analysiere …" : (deck.track?.title ?? "Kein Track geladen"))
                    .font(.rubik(15, .medium)).lineLimit(1)
                    .foregroundStyle(deck.track == nil ? Theme.text3 : Theme.text)
                Text(deck.track.map { $0.artist.isEmpty ? "—" : $0.artist } ?? "Track aus der Bibliothek hierher ziehen")
                    .font(.rubik(12)).foregroundStyle(deck.track == nil ? Theme.text3 : Theme.text2).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(spacing: 0) {
                Text(deck.analysis?.camelot ?? "–").font(.rubik(15, .semibold))
                    .foregroundStyle(Theme.camelotColor(deck.analysis?.camelot ?? ""))
                Text(keyLabel).font(.rubik(10)).foregroundStyle(Theme.text3)
            }.frame(minWidth: 44)
            VStack(alignment: .trailing, spacing: 0) {
                Text(deck.bpm() > 0 ? String(format: "%.1f", deck.currentBpm()) : "–")
                    .font(.rubik(20, .semibold))
                let pct = (deck.tempoRatio() - 1) * 100
                Text(String(format: "%@%.2f%%", pct >= 0 ? "+" : "", pct)).font(.rubik(10)).foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Theme.well, in: .rect(cornerRadius: 10))
        }
    }

    private var keyLabel: String {
        guard let a = deck.analysis else { return "" }
        let semis = deck.keylock ? 0 : 12 * log2(deck.tempoRatio())
        return abs(semis) >= 0.5 ? "\(a.key) \(semis > 0 ? "+" : "")\(Int(semis.rounded()))" : a.key
    }

    private var timeBar: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { _ in
            let pos = deck.position()
            let beat = deck.loaded && deck.beatPeriod() > 0 ? Int(floor(deck.beatIndex(at: pos))) : -1
            HStack {
                Text(timeString(pos, tenths: true))
                Spacer()
                HStack(spacing: 3) {
                    ForEach(0..<4) { i in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(beat >= 0 && ((beat % 4) + 4) % 4 == i ? (i == 0 ? Color.white : accent) : Theme.panel3)
                            .frame(width: 26, height: 5)
                    }
                }
                Spacer()
                Text("-" + timeString(max(0, deck.duration - pos), tenths: true))
                    .foregroundStyle(deck.isPlaying && deck.duration - pos < 30 ? Theme.red : Theme.text2)
            }
            .font(.rubik(12, .medium))
            .foregroundStyle(Theme.text2)
        }
    }

    private var transport: some View {
        VStack(spacing: 8) {
            Button("SYNC") { model.toggleSync(deck) }.buttonStyle(DJButtonStyle(active: deck.syncOn, color: accent))
            Button("MASTER") { model.setMaster(deck) }.buttonStyle(DJButtonStyle(active: deck.isMaster, color: Theme.yellow))
            Spacer(minLength: 0)
            PressButton(onPress: { deck.cueDown() }, onRelease: { deck.cueUp(); model.persist(deck) }) {
                Text("CUE").font(.rubik(12, .semibold))
                    .foregroundStyle(atCue ? Theme.orange : Theme.text2)
                    .frame(width: 58, height: 58)
                    .background(Theme.panel2, in: .circle)
                    .overlay(Circle().strokeBorder(atCue ? Theme.orange : .clear, lineWidth: 2))
                    .contentShape(.circle)
            }
            Button { model.togglePlay(deck) } label: {
                Image(systemName: deck.isPlaying && !deck.cuePreviewing ? "pause.fill" : "play.fill")
                    .font(.rubik(20))
                    .foregroundStyle(deck.isPlaying ? Theme.night : Theme.accent)
                    .frame(width: 58, height: 58)
                    .background(deck.isPlaying ? Theme.green : .white, in: .circle)
                    .contentShape(.circle)
            }.buttonStyle(.plain)
        }
    }

    private var atCue: Bool { deck.loaded && !deck.isPlaying && abs(deck.position() - deck.cuePoint) < 0.03 }

    private let loopPads: [Double] = [0.25, 0.5, 1, 2, 4, 8, 16, 32]
    private let jumpPads: [Double] = [-1, -4, -8, -16, 1, 4, 8, 16]

    private var performance: some View {
        VStack(spacing: 6) {
            HStack {
                PillPicker(selection: $padMode, options: [(0, "HOT CUE"), (1, "LOOP"), (2, "JUMP")], height: 20, fill: false, inset: 6)
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(0..<8) { i in pad(i) }
            }
            HStack(spacing: 4) {
                Button { deck.resizeLoop(0.5) } label: { Text("½").fixedSize() }
                Button { deck.autoLoop() } label: { Text(loopLabel).fixedSize() }.buttonStyle(DJButtonStyle(active: deck.loop.on, color: Theme.green))
                Button { deck.resizeLoop(2) } label: { Text("2×").fixedSize() }
                Button { deck.loopIn() } label: { Text("IN").fixedSize() }.help("Loop In")
                Button { deck.loopOut() } label: { Text("OUT").font(.rubik(9, .semibold)).fixedSize() }.help("Loop Out")
            }.buttonStyle(DJButtonStyle())
            HStack(spacing: 4) {
                Button("◀") { deck.beatJump(-deck.jumpBeats) }
                Button(String(Int(deck.jumpBeats))) {
                    let j: [Double] = [1, 2, 4, 8, 16, 32]
                    deck.jumpBeats = j[((j.firstIndex(of: deck.jumpBeats) ?? 2) + 1) % j.count]
                }
                Button("▶") { deck.beatJump(deck.jumpBeats) }
                Button { deck.reloop() } label: { Image(systemName: deck.loop.on ? "xmark" : "repeat").font(.rubik(9, .semibold)) }
                    .buttonStyle(DJButtonStyle(active: deck.loop.on, color: Theme.green)).help(deck.loop.on ? "Loop verlassen" : "Reloop")
                Button("Q") { deck.quantize.toggle() }.buttonStyle(DJButtonStyle(active: deck.quantize, color: Theme.deckColors[0], textOnActive: .white))
                Button("⏏") { if !deck.isPlaying { deck.unload() } }
            }.buttonStyle(DJButtonStyle())
        }
    }

    private var loopLabel: String {
        let b = deck.loop.on ? deck.loop.beats : loopSizes[deck.loopSizeIndex]
        return b >= 1 ? String(Int(b.rounded())) : "1/\(Int((1 / b).rounded()))"
    }

    @ViewBuilder private func pad(_ i: Int) -> some View {
        let (title, sub, color, on): (String, String, Color?, Bool) = {
            switch padMode {
            case 0:
                if let c = deck.hotCues[i] { return (String(Array("ABCDEFGH")[i]), timeString(c.t, tenths: true), Color(hex: c.color), false) }
                return (String(Array("ABCDEFGH")[i]), "", nil, false)
            case 1:
                let b = loopPads[i]
                return (b >= 1 ? String(Int(b)) : "1/\(Int(1 / b))", "BEAT", Theme.green, deck.loop.on && abs(deck.loop.beats - b) < 1e-6)
            default:
                let b = jumpPads[i]
                return ((b < 0 ? "◀ " : "") + String(Int(abs(b))) + (b > 0 ? " ▶" : ""), "BEAT", Theme.deckColors[0], false)
            }
        }()
        Button {
            switch padMode {
            case 0:
                if Platform.shiftPressed { deck.deleteHotCue(i) } else { deck.hotCue(i) }
                model.persist(deck)
            case 1:
                deck.loopSizeIndex = loopSizes.firstIndex(of: loopPads[i]) ?? deck.loopSizeIndex
                deck.autoLoop(loopPads[i])
            default: deck.beatJump(jumpPads[i])
            }
        } label: {
            VStack(spacing: 1) {
                Text(title).font(.rubik(12, .semibold))
                if !sub.isEmpty { Text(sub).font(.rubik(9)).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .foregroundStyle(on ? Theme.night : (color == nil ? Theme.text3 : .white))
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(on ? (color ?? Theme.panel2) : (color?.opacity(0.3) ?? Theme.panel2), in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(color ?? .clear))
            .contentShape(.rect(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .contextMenu { if padMode == 0, deck.hotCues[i] != nil { Button("Hot Cue löschen") { deck.deleteHotCue(i); model.persist(deck) } } }
    }

    private var tempo: some View {
        VStack(spacing: 4) {
            Button("±\(Int(tempoRanges[deck.rangeIndex] * 100))%") { deck.cycleRange() }.buttonStyle(DJButtonStyle())
            Fader(value: Binding(get: { deck.pitch }, set: { deck.setPitch($0) }), range: -1...1, defaultValue: 0, vertical: true, inverted: true, centerMark: true, color: accent)
                .frame(width: 30)
            HStack(spacing: 2) {
                PressButton(onPress: { deck.setBend(-0.04) }, onRelease: { deck.setBend(0) }) {
                    Text("−").font(.rubik(11, .semibold)).frame(width: 20, height: 20).background(Theme.panel2, in: .circle)
                }
                PressButton(onPress: { deck.setBend(0.04) }, onRelease: { deck.setBend(0) }) {
                    Text("+").font(.rubik(11, .semibold)).frame(width: 20, height: 20).background(Theme.panel2, in: .circle)
                }
            }
            Button("KEY") { deck.keylock.toggle() }.buttonStyle(DJButtonStyle(active: deck.keylock, color: Theme.purple))
            Button("0") { deck.setPitch(0) }.buttonStyle(DJButtonStyle())
        }
    }

    private var fxRow: some View {
        HStack(spacing: 6) {
            Text("FX").font(.rubik(10, .semibold)).foregroundStyle(Theme.text3)
            Menu {
                Picker("Effekt", selection: $deck.fxType) {
                    ForEach(FxType.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(deck.fxType.rawValue)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.rubik(9))
                }
                .font(.rubik(11, .medium)).foregroundStyle(Theme.text)
                .padding(.horizontal, 10).frame(width: 100, height: 22)
                .background(Theme.panel2, in: .capsule).contentShape(.capsule)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Button("◀") { let b: [Double] = [0.125, 0.25, 0.5, 0.75, 1, 2, 4]; deck.fxBeats = b[max(0, (b.firstIndex(of: deck.fxBeats) ?? 2) - 1)] }
                .buttonStyle(DJButtonStyle(fill: false))
            Text(deck.fxBeats >= 1 ? String(Int(deck.fxBeats)) : "1/\(Int((1 / deck.fxBeats).rounded()))")
                .font(.rubik(11, .medium)).frame(width: 32)
            Button("▶") { let b: [Double] = [0.125, 0.25, 0.5, 0.75, 1, 2, 4]; deck.fxBeats = b[min(b.count - 1, (b.firstIndex(of: deck.fxBeats) ?? 2) + 1)] }
                .buttonStyle(DJButtonStyle(fill: false))
            Spacer()
            Knob(value: $deck.fxAmount, defaultValue: 0.5, color: accent, size: 28)
            Button("ON") { deck.fxOn.toggle() }.buttonStyle(DJButtonStyle(active: deck.fxOn, color: Theme.purple, fill: false))
        }
        .padding(.top, 6)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .top)
    }
}
