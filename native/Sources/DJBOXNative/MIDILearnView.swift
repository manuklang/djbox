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
                    Text("MIDI-Learn").font(.rubik(20, .medium))
                    Text("Funktion wählen, „Lernen“ klicken, dann am Controller einen Regler bewegen oder eine Taste drücken.")
                        .font(.rubik(11)).foregroundStyle(Theme.text2)
                }
                Spacer()
                TextField("Suchen", text: $filter).textFieldStyle(.plain).padding(.horizontal, 12).frame(width: 170, height: 30)
                    .background(Theme.panel2, in: .capsule)
            }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups, id: \.0) { group, items in
                            Section {
                                ForEach(items) { row($0) }
                            } header: {
                                Text(group.uppercased()).font(.rubik(10, .semibold)).foregroundStyle(Theme.text3)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                                    .background(Theme.shell)
                            }
                        }
                    }
                    .padding(.trailing, 6)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("GERÄTE").font(.rubik(10, .semibold)).foregroundStyle(Theme.text3)
                    if midi.devices.isEmpty {
                        Text("Kein MIDI-Gerät angeschlossen").font(.rubik(11)).foregroundStyle(Theme.text3)
                    }
                    ForEach(midi.devices, id: \.self) { n in
                        HStack(spacing: 5) {
                            Circle().fill(Theme.green).frame(width: 6, height: 6)
                            Text(n).font(.rubik(11)).lineLimit(1)
                            if GRV6.matches(n) { Text("eigenes Mapping").font(.rubik(9)).foregroundStyle(Theme.text3) }
                        }
                    }
                    Text("MIDI-MONITOR").font(.rubik(10, .semibold)).foregroundStyle(Theme.text3).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(midi.monitor.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.rubik(10)).foregroundStyle(Theme.text2).lineLimit(1)
                        }
                        if midi.monitor.isEmpty { Text("–").foregroundStyle(Theme.text3) }
                    }
                    Spacer()
                    Text("Gelernte Zuweisungen haben Vorrang vor dem DDJ-GRV6-Mapping. Fader brauchen einen CC (oder Pitch Bend); Regler greifen erst, wenn sie den Wert in der App erreichen (Soft Takeover).")
                        .font(.rubik(10)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 230)
            }
            HStack {
                Button("Alle Zuweisungen löschen") { midi.clearAllBindings() }
                    .buttonStyle(PillButtonStyle()).disabled(midi.learnMap.bindings.isEmpty)
                Spacer()
                Text("\(midi.learnMap.bindings.count) Zuweisungen").font(.rubik(11)).foregroundStyle(Theme.text3)
                Button("Fertig") { midi.learnTarget = nil; dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PillButtonStyle(prominent: true))
            }
        }
        .padding(20)
        .font(.rubik(13))
        .foregroundStyle(Theme.text)
        .frame(maxWidth: Platform.isPhone ? .infinity : 740, maxHeight: Platform.isPhone ? .infinity : 580)
        .frame(width: Platform.isPhone ? nil : 740, height: Platform.isPhone ? nil : 580)
        .background(Theme.shell)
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
                Text(t.title).font(.rubik(12, .medium))
                Text(kindLabel(t.kind)).font(.rubik(9)).foregroundStyle(Theme.text3)
            }
            Spacer()
            Text(learning ? "Regler bewegen / Taste drücken …" : (key.map { MIDILearn.describe($0) } ?? "—"))
                .font(.rubik(11))
                .foregroundStyle(learning ? Theme.orange : (key == nil ? Theme.text3 : Theme.text))
            Button(learning ? "Abbrechen" : "Lernen") { midi.startLearning(t.id) }
                .buttonStyle(DJButtonStyle(active: learning, color: Theme.orange, fill: false)).frame(width: 80)
            Button { midi.clearBinding(t.id) } label: { Image(systemName: "xmark") }
                .buttonStyle(DJButtonStyle(fill: false)).disabled(key == nil).help("Zuweisung löschen")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(learning ? Theme.orange.opacity(0.18) : Theme.panel, in: .rect(cornerRadius: 12))
    }
}
