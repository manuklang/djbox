import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            waveStrip
            HStack(spacing: 8) {
                DeckView(deck: model.decks[0])
                MixerView().frame(width: 264)
                DeckView(deck: model.decks[1])
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(height: 386)
            LibraryPane()
                .frame(minHeight: 160)
        }
        .font(.rubik(13))
        .background { ShellBackground() }
        .ignoresSafeArea()
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t).font(.rubik(13, .medium)).padding(.horizontal, 18).frame(height: 36)
                    .background(Theme.accent, in: .capsule)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
                    .padding(.bottom, 16)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .sheet(isPresented: $model.showMIDILearn) { if let midi = model.midi { MIDILearnView(midi: midi) } }
        #if os(macOS)
        .onAppear { installKeys() }
        .onDisappear { if let m = keyMonitor { NSEvent.removeMonitor(m) } }
        #else
        .fileImporter(isPresented: $model.showFileImporter, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { model.importPicked(urls) }
        }
        #endif
    }

    private var waveStrip: some View {
        VStack(spacing: 4) {
            ForEach(model.decks) { d in
                ZoomWaveform(deck: d, zoom: model.zoom, accent: Theme.deckColors[d.index])
                    .frame(height: 72)
                    .overlay(alignment: .topLeading) {
                        Text(d.name).font(.rubik(11, .semibold)).foregroundStyle(Theme.night)
                            .frame(width: 20, height: 20).background(Theme.deckColors[d.index], in: .circle)
                            .padding(6)
                    }
            }
        }
        .padding(.vertical, 4)
        .background(Theme.well)
        .clipShape(.rect(cornerRadius: 18))
        .overlay(alignment: .trailing) {
            VStack(spacing: 3) {
                Button("−") { model.zoom = max(25, model.zoom / 1.25) }
                Button("+") { model.zoom = min(600, model.zoom * 1.25) }
            }
            .buttonStyle(DJButtonStyle(fill: false)).frame(width: 28).padding(.trailing, 10)
        }
        .padding(.horizontal, 8)
    }

    #if os(macOS)
    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            if let r = NSApp.keyWindow?.firstResponder, r is NSTextView { return e }   // typing in a text field
            let handled = MainActor.assumeIsolated { model.handleKey(e, down: e.type == .keyDown) }
            return handled ? nil : e
        }
    }
    #endif
}

struct TopBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                LogoMark().frame(width: 30, height: 30)
                    .shadow(color: Theme.magenta.opacity(0.8), radius: 8)
                Text("DJBOX").font(.rubik(17, .semibold))
            }
            Spacer()
            AutoMixBar(automix: model.automix)
            Spacer()
            TimelineView(.animation(minimumInterval: 0.2)) { _ in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("MASTER").font(.rubik(9, .semibold)).foregroundStyle(Theme.text3)
                    Text(model.master.map { String(format: "%.1f", $0.currentBpm()) } ?? "–")
                        .font(.rubik(16, .medium))
                    Text("BPM").font(.rubik(9, .semibold)).foregroundStyle(Theme.text3)
                }
                .padding(.horizontal, 12).padding(.vertical, 3)
                .background(Theme.well, in: .capsule)
            }
            Spacer()
            #if os(macOS)
            LinkButton(link: model.link)     // Link needs the multicast entitlement on iPadOS
            #endif
            if let midi = model.midi { ControllerChip(midi: midi) }
            Button { model.toggleRecording() } label: {
                HStack(spacing: 6) {
                    Circle().fill(model.recording ? Theme.red : Theme.red.opacity(0.55)).frame(width: 8, height: 8)
                    Text("REC")
                }
            }
            .buttonStyle(DJButtonStyle(active: model.recording, color: Theme.red, fill: false))
        }
        .padding(.leading, Platform.isPad ? 20 : 84).padding(.trailing, Platform.isPad ? 20 : 12)
        .frame(height: 48)
    }
}

struct ControllerChip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var midi: MIDIController
    var body: some View {
        Button { model.showMIDILearn = true } label: {
            HStack(spacing: 5) {
                Circle().fill(midi.deviceName != nil ? Theme.green : Theme.text3.opacity(0.5)).frame(width: 7, height: 7)
                Text(midi.deviceName ?? "MIDI –").font(.rubik(10, .medium)).lineLimit(1)
                    .foregroundStyle(midi.deviceName != nil ? Theme.text : Theme.text2)
                if !midi.learnMap.bindings.isEmpty {
                    Text("\(midi.learnMap.bindings.count)").font(.rubik(9, .semibold)).foregroundStyle(Theme.orange)
                }
            }
            .padding(.horizontal, 8).frame(height: 22).frame(maxWidth: 150)
            .background(Theme.panel2, in: .capsule)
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
            .buttonStyle(DJButtonStyle(active: automix.enabled, color: Theme.purple, fill: false))
            .fixedSize()
            PillPicker(selection: $automix.mode, options: AutoMix.Mode.allCases.map { ($0, $0.rawValue) }, fill: false)
            .help("Smart: passende Tonart, Tempo und Energie · Liste: Reihenfolge der aktuellen Liste")
            if automix.enabled {
                TimelineView(.animation(minimumInterval: 0.25)) { _ in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(automix.statusText).font(.rubik(10, .semibold))
                        Text([automix.nextTitle.map { "Nächster: \($0)" }, automix.planInfo].compactMap { $0 }.joined(separator: " · "))
                            .font(.rubik(9)).foregroundStyle(Theme.text3).lineLimit(1)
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
                    Text("\(link.peers)").font(.rubik(9, .semibold))
                        .padding(.horizontal, 4).background(Capsule().fill(.black.opacity(0.25)))
                }
            }
        }
        .buttonStyle(DJButtonStyle(active: link.enabled, color: Theme.yellow, fill: false))
        .fixedSize()
        .help(link.enabled ? "Ableton Link: \(link.peers) weitere App(s) · \(String(format: "%.1f", link.sessionBpm)) BPM" : "Ableton Link: Tempo und Takt mit Live, Traktor, Rekordbox, iOS-Apps … im Netzwerk teilen")
    }
}
