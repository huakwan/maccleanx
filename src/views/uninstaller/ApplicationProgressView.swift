import SwiftUI

struct ApplicationProgressView: View {
    let symbol: String
    let title: String
    let message: String
    var theme: SectionTheme = .applications

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            animatedIcon
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(theme.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var animatedIcon: some View {
        ZStack {
            RadialGradient(
                colors: [theme.accent.opacity(0.32), .clear],
                center: .center,
                startRadius: 30,
                endRadius: 112
            )

            Circle()
                .strokeBorder(.white.opacity(0.20), lineWidth: 2)
                .frame(width: 162, height: 162)

            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let period = 1.8
                let elapsed = timeline.date.timeIntervalSinceReferenceDate
                let turn = elapsed.truncatingRemainder(dividingBy: period) / period

                Circle()
                    .trim(from: 0, to: 0.26)
                    .stroke(.white.opacity(0.93), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .frame(width: 160, height: 160)
                    .rotationEffect(.degrees(reduceMotion ? -90 : turn * 360))
            }

            Image(systemName: symbol)
                .font(.system(size: 59, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 134, height: 134)
                .background {
                    Circle().fill(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom)
                    )
                }
                .overlay { Circle().strokeBorder(.white.opacity(0.28)) }
        }
        .frame(width: 224, height: 224)
    }
}
