import SwiftUI
import DJBOXCore

/// MIDI-Learn: pick a function, press "Lernen", move a knob / press a button on any controller.
struct MIDILearnView: View {
    @ObservedObject var midi: MIDIController
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""

    private var groups: [(String, [MIDILearn.Target])] {
        let terms = filter.lowercased()
        var order: [String] = []
        var map: [String: [MIDILearn.Target]] = [:]
        for t in MIDILearn.targets where terms.isEmpty || "\(t.group) \(t.title)".lowercased().contains(terms) {
            if map[t.group] == nil { order.append(t.group) }
            map[t.group, default: []].append(t)
        }
        return order.map { ($0, map[$0]!) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MIDI-Learn").font(.system(size: 16, weight: .heavy))
                    Text("Funktion wählen, „Lernen“ klicken, dann am Controller einen Regler bewegen oder eine Taste drücken.")
                        .font(.system(size: 11)).foregroundStyle(Theme.text2)
                }
                Spacer()
                TextField("Suchen", text: $filter).textFieldStyle(.roundedBorder).frame(width: 160)
            }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups, id: \.0) { group, items in
                            Section {
                                ForEach(items) { row($0) }
                            } header: {
                                Text(group.uppercased()).font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.text3)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                                    .background(Theme.panel)
                            }
                        }
                    }
                    .padding(.trailing, 6)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("GERÄTE").font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.text3)
                    if midi.devices.isEmpty {
                        Text("Kein MIDI-Gerät angeschlossen").font(.system(size: 11)).foregroundStyle(Theme.text3)
                    }
                    ForEach(midi.devices, id: \.self) { n in
                        HStack(spacing: 5) {
                            Circle().fill(Theme.green).frame(width: 6, height: 6)
                            Text(n).font(.system(size: 11)).lineLimit(1)
                            if GRV6.matches(n) { Text("eigenes Mapping").font(.system(size: 9)).foregroundStyle(Theme.text3) }
                        }
                    }
                    Text("MIDI-MONITOR").font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.text3).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(midi.monitor.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.text2).lineLimit(1)
                        }
                        if midi.monitor.isEmpty { Text("–").foregroundStyle(Theme.text3) }
                    }
                    Spacer()
                    Text("Gelernte Zuweisungen haben Vorrang vor dem DDJ-GRV6-Mapping. Fader brauchen einen CC (oder Pitch Bend); Regler greifen erst, wenn sie den Wert in der App erreichen (Soft Takeover).")
                        .font(.system(size: 10)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 230)
            }
            HStack {
                Button("Alle Zuweisungen löschen") { midi.clearAllBindings() }
                    .buttonStyle(DJButtonStyle(fill: false)).disabled(midi.learnMap.bindings.isEmpty)
                Spacer()
                Text("\(midi.learnMap.bindings.count) Zuweisungen").font(.system(size: 11)).foregroundStyle(Theme.text3)
                Button("Fertig") { midi.learnTarget = nil; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 720, height: 560)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
        .onDisappear { midi.learnTarget = nil }
    }

    private func kindLabel(_ k: MIDILearn.Kind) -> String {
        switch k { case .button: return "Taste"; case .hold: return "Taste (halten)"; case .range: return "Fader / Regler"; case .relative: return "Encoder" }
    }

    @ViewBuilder private func row(_ t: MIDILearn.Target) -> some View {
        let learning = midi.learnTarget == t.id
        let key = midi.binding(for: t.id)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(t.title).font(.system(size: 12, weight: .semibold))
                Text(kindLabel(t.kind)).font(.system(size: 9)).foregroundStyle(Theme.text3)
            }
            Spacer()
            Text(learning ? "Regler bewegen / Taste drücken …" : (key.map { MIDILearn.describe($0) } ?? "—"))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(learning ? Theme.orange : (key == nil ? Theme.text3 : Theme.text))
            Button(learning ? "Abbrechen" : "Lernen") { midi.startLearning(t.id) }
                .buttonStyle(DJButtonStyle(active: learning, color: Theme.orange, fill: false)).frame(width: 80)
            Button { midi.clearBinding(t.id) } label: { Image(systemName: "xmark") }
                .buttonStyle(DJButtonStyle(fill: false)).disabled(key == nil).help("Zuweisung löschen")
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(learning ? Theme.orange.opacity(0.12) : Theme.panel2))
    }
}
