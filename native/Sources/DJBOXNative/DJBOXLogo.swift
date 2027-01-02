import SwiftUI

/// The DJBOX logo: "DJ" in Rubik above a crossfader whose cap runs from deck A (blue) to deck B (pink).
/// Same artwork as the app icon (native/Resources/Icon/AppIcon.svg). Scales to its frame (square).
struct LogoMark: View {
    var color: Color = .white

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            VStack(spacing: s * 0.06) {
                Text("DJ")
                    .font(.custom(RubikWeight.semibold.rawValue, fixedSize: s * 0.56))
                    .kerning(-s * 0.02)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                ZStack {
                    Capsule().fill(color.opacity(0.25)).frame(width: s * 0.9, height: s * 0.05)
                    RoundedRectangle(cornerRadius: s * 0.05)
                        .fill(LinearGradient(colors: Theme.deckColors, startPoint: .leading, endPoint: .trailing))
                        .frame(width: s * 0.2, height: s * 0.18)
                        .overlay(Capsule().fill(Theme.night.opacity(0.55)).frame(width: max(1, s * 0.016), height: s * 0.12))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
