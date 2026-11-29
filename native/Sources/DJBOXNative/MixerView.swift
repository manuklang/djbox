import SwiftUI

struct ChannelStrip: View {
    @ObservedObject var deck: Deck
    var accent: Color { Theme.deckColors[deck.index] }

    var body: some View {
        VStack(spacing: 6) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text(deck.name).font(.system(size: 11, weight: .black)).foregroundStyle(accent)
                    Knob(value: $deck.trim, bipolar: true, color: Theme.text2, label: "TRIM", size: 30)
                }
                GridRow {
                    Knob(value: $deck.high, bipolar: true, color: accent, label: "HI", size: 30)
                    Knob(value: $deck.mid, bipolar: true, color: accent, label: "MID", size: 30)
                }
                GridRow {
                    Knob(value: $deck.low, bipolar: true, color: accent, label: "LOW", size: 30)
                    Knob(value: $deck.filter, range: -1...1, defaultValue: 0, bipolar: true, color: Theme.purple, label: "FILTER", size: 30)
                }
            }
            .padding(.top, 2)
            HStack(spacing: 6) {
                Meter(peak: { (deck.peakL, deck.peakR) }).frame(width: 10)
                Fader(value: $deck.fader, defaultValue: 1, color: accent).frame(width: 30)
            }
            .frame(minHeight: 60, maxHeight: .infinity)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel2))
    }
}

struct MixerView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top) {
                Knob(value: $model.masterVolume, defaultValue: 0.8, color: Theme.text, label: "MASTER", size: 26)
                Spacer()
                VStack(spacing: 2) {
                    Meter(peak: { (model.engine.masterPeakL, model.engine.masterPeakR) }, segments: 24).frame(width: 22, height: 30)
                    Text("MASTER").font(.system(size: 8, weight: .heavy)).foregroundStyle(Theme.text3)
                }
                Spacer()
                Toggle("Auto-Gain", isOn: $model.autoGain).toggleStyle(.switch).controlSize(.mini).font(.system(size: 9))
            }
            .padding(.bottom, 2)
            .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
            HStack(spacing: 6) {
                ChannelStrip(deck: model.decks[0])
                ChannelStrip(deck: model.decks[1])
            }
            HStack(spacing: 6) {
                Text("A").font(.system(size: 10, weight: .black)).foregroundStyle(Theme.text3)
                Fader(value: $model.crossfader, range: -1...1, defaultValue: 0, vertical: false, centerMark: true, color: Theme.text2)
                    .frame(height: 30)
                Text("B").font(.system(size: 10, weight: .black)).foregroundStyle(Theme.text3)
            }
            Picker("", selection: $model.xfCurve) {
                Text("DIP").tag(0); Text("SMOOTH").tag(1); Text("CUT").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
        }
        .padding(8)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }
}
