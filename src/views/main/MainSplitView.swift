import SwiftUI

enum AppPalette {
    static let backgroundStart = Color(red: 4.0 / 255, green: 37.0 / 255, blue: 91.0 / 255)
    static let backgroundEnd = Color(red: 0, green: 105.0 / 255, blue: 200.0 / 255)
    static let backgroundGlow = Color(red: 0, green: 111.0 / 255, blue: 206.0 / 255)
    static let sidebarTop = Color(red: 4.0 / 255, green: 21.0 / 255, blue: 57.0 / 255)
    static let sidebarBottom = Color(red: 3.0 / 255, green: 55.0 / 255, blue: 107.0 / 255)
    static let accent = Color(red: 0.48, green: 0.78, blue: 1)
    static let secondary = Color(red: 0.72, green: 0.81, blue: 0.94)
    static let surface = Color.white.opacity(0.055)
    static let selected = Color.white.opacity(0.18)
    static let border = Color.white.opacity(0.10)
    static let control = Color.black.opacity(0.19)
}

struct MainSplitView: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
            UninstallerView(state: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { mainBackground }
        }
        .foregroundStyle(.white)
        .tint(AppPalette.accent)
        .ignoresSafeArea(.container, edges: .top)
        .task { await state.refresh() }
        .task { await state.monitorStorage() }
    }

    private var mainBackground: some View {
        LinearGradient(
            colors: [AppPalette.backgroundStart, AppPalette.backgroundEnd],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            RadialGradient(
                colors: [AppPalette.backgroundGlow.opacity(0.38), .clear],
                center: UnitPoint(x: 0.94, y: 0.08),
                startRadius: 0,
                endRadius: 420
            )
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 23) {
            Text("MacCleanX")
                .font(.system(size: 20, weight: .semibold))
                .padding(.horizontal, 8)

            Label {
                Text("Applications").font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "shippingbox")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(AppPalette.selected, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityAddTraits(.isSelected)

            Spacer()

            SidebarStorageFooter(state: state)
        }
        .padding(.horizontal, 14)
        .padding(.top, 44)
        .padding(.bottom, 20)
        .frame(maxHeight: .infinity)
        .background {
            LinearGradient(
                colors: [AppPalette.sidebarTop, AppPalette.sidebarBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}
