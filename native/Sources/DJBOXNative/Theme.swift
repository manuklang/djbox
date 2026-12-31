import SwiftUI

/// Colours, type and shared surfaces, the same look as Auto-Tagger: dark indigo shell with raised cards and the
/// library on a white card. The look does not follow the system appearance.
enum Theme {
    static let accent = Color(hex: "3c3abe")
    static let magenta = Color(hex: "c22e87")
    static let shell = Color(hex: "272645")
    static let night = Color(hex: "101032")
    static let card = Color(hex: "fcfcff")
    static let darkCard = Color(hex: "17162f")

    /// Text on the white card.
    static let ink = Color(hex: "2d2e37")
    static let inkSecondary = Color(hex: "66667a")
    static let cardRed = Color(hex: "c22133")

    /// Displays and fader slots, sunk into a card.
    static let well = Color(hex: "121130")
    /// Raised card on the shell, and controls on such a card.
    static let panel = Color.white.opacity(0.07)
    static let panel2 = Color.white.opacity(0.1)
    static let panel3 = Color.white.opacity(0.18)
    static let line = Color.white.opacity(0.12)
    static let line2 = Color.white.opacity(0.18)

    static let text = Color.white
    static let text2 = Color.white.opacity(0.78)
    static let text3 = Color.white.opacity(0.64)

    static let green = Color(hex: "4fe39a")
    static let red = Color(hex: "ff5470")
    static let orange = Color(hex: "ffb04a")
    static let yellow = Color(hex: "ffd45c")
    static let purple = Color(hex: "c79bff")
    static let deckColors = [Color(hex: "8fa6ff"), Color(hex: "ff7dbb")]
    static let wfLow = Color(hex: "5a58f0")
    static let wfMid = Color(hex: "e0509f")
    static let wfHigh = Color(hex: "f4efff")

    static func camelotColor(_ c: String) -> Color {
        let colors = ["3ee8c4", "5bf08a", "a6f04b", "e4e443", "ffc54a", "ff9a5a", "ff7a8a", "ff6fbf", "d483ff", "a493ff", "7aa6ff", "4ccff0"]
        guard let n = Int(c.dropLast()), n >= 1, n <= 12 else { return text3 }
        return Color(hex: colors[n - 1])
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

enum RubikWeight: String {
    case regular = "Rubik-Regular"
    case medium = "Rubik-Medium"
    case semibold = "Rubik-SemiBold"
}

extension Font {
    /// Rubik ships in the app bundle (`Resources/Fonts`, registered by Info.plist). Started without a bundle
    /// (`swift run`), SwiftUI falls back to the system font. Digits all have the same width, so times and BPM stand still.
    static func rubik(_ size: CGFloat, _ weight: RubikWeight = .regular) -> Font {
        .custom(weight.rawValue, fixedSize: size).monospacedDigit()
    }
}

/// Window background behind the cards.
struct ShellBackground: View {
    var body: some View {
        Theme.shell
            .overlay {
                RadialGradient(colors: [Theme.magenta.opacity(0.42), .clear], center: UnitPoint(x: 0.02, y: 0.04),
                               startRadius: 0, endRadius: 520)
            }
            .overlay {
                RadialGradient(colors: [Theme.accent.opacity(0.5), .clear], center: UnitPoint(x: 0.2, y: 1),
                               startRadius: 0, endRadius: 620)
            }
    }
}

/// Indigo-to-magenta artwork, behind the logo where a deck has no track.
struct BrandGradient: View {
    var body: some View {
        LinearGradient(colors: [Theme.accent, Theme.night], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                LinearGradient(colors: [.clear, Theme.magenta.opacity(0.55)], startPoint: .center, endPoint: .bottomTrailing)
            }
    }
}

/// Capsule button for sheets, empty states and the sidebar. `prominent` is the one main action of its area.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let light = scheme == .light
        configuration.label
            .font(.rubik(12, .medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: height)
            .foregroundStyle(prominent ? (light ? .white : Theme.accent) : (light ? Theme.accent : .white))
            .background(prominent ? (light ? Theme.accent : .white) : (light ? Theme.accent.opacity(0.1) : .white.opacity(0.16)), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// Segmented choice as a row of capsules.
struct PillPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var height: CGFloat = 22
    var fill = true
    var inset: CGFloat = 9

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = selection == option.value
                Button { selection = option.value } label: {
                    Text(option.title).font(.rubik(10, .medium)).lineLimit(1).fixedSize()
                        .padding(.horizontal, inset)
                        .frame(maxWidth: fill ? .infinity : nil).frame(height: height - 4)
                        .foregroundStyle(on ? Theme.accent : Theme.text2)
                        .background(on ? Color.white : .clear, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.panel2, in: .capsule)
    }
}
