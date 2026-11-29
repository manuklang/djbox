import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            waveStrip
            HStack(spacing: 6) {
                DeckView(deck: model.decks[0])
                MixerView().frame(width: 280)
                DeckView(deck: model.decks[1])
            }
            .padding(6)
            .frame(height: 360)
            .clipped()
            LibraryPane()
                .frame(minHeight: 160)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: "222839")))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line2))
                    .padding(.bottom, 16)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .sheet(isPresented: $model.showMIDILearn) { if let midi = model.midi { MIDILearnView(midi: midi) } }
        .onAppear { installKeys() }
        .onDisappear { if let m = keyMonitor { NSEvent.removeMonitor(m) } }
    }

    private var waveStrip: some View {
        VStack(spacing: 4) {
            ForEach(model.decks) { d in
                ZoomWaveform(deck: d, zoom: model.zoom, accent: Theme.deckColors[d.index])
                    .frame(height: 72)
                    .overlay(alignment: .topLeading) {
                        Text(d.name).font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
                            .frame(width: 18, height: 18).background(RoundedRectangle(cornerRadius: 4).fill(Theme.deckColors[d.index]))
                            .padding(6)
                    }
            }
        }
        .padding(.vertical, 4)
        .background(Color(hex: "07080c"))
        .overlay(alignment: .trailing) {
            VStack(spacing: 3) {
                Button("−") { model.zoom = max(25, model.zoom / 1.25) }
                Button("+") { model.zoom = min(600, model.zoom * 1.25) }
            }
            .buttonStyle(DJButtonStyle(fill: false)).frame(width: 26).padding(.trailing, 8)
        }
    }

    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            if let r = NSApp.keyWindow?.firstResponder, r is NSTextView { return e }   // typing in a text field
            let handled = MainActor.assumeIsolated { model.handleKey(e, down: e.type == .keyDown) }
            return handled ? nil : e
        }
    }
}

struct TopBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Circle().fill(Theme.deckColors[0]).frame(width: 9, height: 9)
                    Circle().fill(Theme.deckColors[1]).frame(width: 9, height: 9)
                }
                Text("DJBOX").font(.system(size: 13, weight: .heavy)).kerning(2.3)
                Text("NATIVE").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.text3).kerning(1.5)
            }
            Spacer()
            AutoMixBar(automix: model.automix)
            Spacer()
            TimelineView(.animation(minimumInterval: 0.2)) { _ in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("MASTER").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.text3)
                    Text(model.master.map { String(format: "%.1f", $0.currentBpm()) } ?? "–")
                        .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    Text("BPM").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.text3)
                }
                .padding(.horizontal, 12).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: "0b0d12")))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line))
            }
            Spacer()
            LinkButton(link: model.link)
            if let midi = model.midi { ControllerChip(midi: midi) }
            Button { model.toggleRecording() } label: {
                HStack(spacing: 6) {
                    Circle().fill(model.recording ? Theme.red : Color(hex: "5a2030")).frame(width: 8, height: 8)
                    Text("REC")
                }
            }
            .buttonStyle(DJButtonStyle(active: model.recording, color: Theme.red, textOnActive: .white, fill: false))
        }
        .padding(.leading, 78).padding(.trailing, 12)
        .frame(height: 40)
        .background(LinearGradient(colors: [Color(hex: "141821"), Color(hex: "0f1218")], startPoint: .top, endPoint: .bottom))
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }
}

struct ControllerChip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var midi: MIDIController
    var body: some View {
        Button { model.showMIDILearn = true } label: {
            HStack(spacing: 5) {
                Circle().fill(midi.deviceName != nil ? Theme.green : Theme.text3.opacity(0.5)).frame(width: 7, height: 7)
                Text(midi.deviceName ?? "MIDI –").font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(midi.deviceName != nil ? Theme.text : Theme.text3)
                if !midi.learnMap.bindings.isEmpty {
                    Text("\(midi.learnMap.bindings.count)").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundStyle(Theme.orange)
                }
            }
            .padding(.horizontal, 8).frame(height: 22).frame(maxWidth: 150)
            .background(Capsule().fill(Color(hex: "0b0d12")))
            .overlay(Capsule().stroke(Theme.line))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("MIDI: DDJ-GRV6 wird automatisch erkannt · Klick öffnet MIDI-Learn für jeden anderen Controller")
    }
}

struct AutoMixBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var automix: AutoMix

    var body: some View {
        HStack(spacing: 6) {
            Button { automix.toggle() } label: {
                HStack(spacing: 4) { Image(systemName: "wand.and.stars"); Text("AUTO-MIX") }
            }
            .buttonStyle(DJButtonStyle(active: automix.enabled, color: Theme.purple, textOnActive: .white, fill: false))
            .fixedSize()
            Picker("", selection: $automix.mode) {
                ForEach(AutoMix.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.mini).frame(width: 96)
            .help("Smart: passende Tonart, Tempo und Energie · Liste: Reihenfolge der aktuellen Liste")
            if automix.enabled {
                TimelineView(.animation(minimumInterval: 0.25)) { _ in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(automix.statusText).font(.system(size: 10, weight: .bold, design: .monospaced))
                        Text([automix.nextTitle.map { "Nächster: \($0)" }, automix.planInfo].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 9)).foregroundStyle(Theme.text3).lineLimit(1)
                    }
                    .frame(width: 190, alignment: .leading)
                }
                Button("MIX JETZT") { automix.mixNow() }.buttonStyle(DJButtonStyle(fill: false)).fixedSize()
                    .disabled(automix.state != .waiting)
                Button { automix.skipNext() } label: { Image(systemName: "forward.end") }
                    .buttonStyle(DJButtonStyle(fill: false)).help("Anderen nächsten Track wählen")
                    .disabled(automix.state != .waiting)
            }
        }
    }
}

struct LinkButton: View {
    @ObservedObject var link: LinkSync
    var body: some View {
        Button { link.toggle() } label: {
            HStack(spacing: 4) {
                Text("LINK")
                if link.enabled {
                    Text("\(link.peers)").font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 4).background(Capsule().fill(.black.opacity(0.25)))
                }
            }
        }
        .buttonStyle(DJButtonStyle(active: link.enabled, color: Color(hex: "ffd60a"), fill: false))
        .fixedSize()
        .help(link.enabled ? "Ableton Link: \(link.peers) weitere App(s) · \(String(format: "%.1f", link.sessionBpm)) BPM" : "Ableton Link: Tempo und Takt mit Live, Traktor, Rekordbox, iOS-Apps … im Netzwerk teilen")
    }
}
