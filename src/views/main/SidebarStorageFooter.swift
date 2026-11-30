import SwiftUI

struct SidebarStorageFooter: View {
    @ObservedObject var state: AppState

    private static let dangerColor = Color(red: 0.88, green: 0.28, blue: 0.30)
    private static let nearlyFullColor = Color(red: 0.92, green: 0.32, blue: 0.34)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let disk = state.diskSpace {
                diskSection(disk)
            }
            trashCard
        }
    }

    private func diskSection(_ disk: DiskSpaceInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 13))
                    .accessibilityHidden(true)

                Text(disk.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }

            usageBar(fraction: disk.usedFraction, isNearlyFull: disk.isNearlyFull)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(formattedSize(disk.availableBytes)) free of \(formattedSize(disk.totalBytes))")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(AppPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 4)

                Text("\(disk.freePercent)%")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(disk.isNearlyFull ? Self.nearlyFullColor : .white)
                    .fixedSize()
            }
        }
    }

    private func usageBar(fraction: Double, isNearlyFull: Bool) -> some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width * fraction)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                Capsule()
                    .fill(isNearlyFull ? Self.nearlyFullColor : Color.white)
                    .frame(width: width)
                    .animation(.easeOut(duration: 0.25), value: fraction)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private var trashCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 14))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Trash")
                        .font(.system(size: 13, weight: .semibold))

                    Text(trashSubtitle)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(AppPalette.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 4)

                if state.isEmptyingTrash {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    let canEmpty = state.trashStatus.hasItems &&
                        !state.isRemoving && !state.isEmptyingTrash && !state.isCleaningJunk && !state.isRemovingOrphans
                    Button(state.isConfirmingEmptyTrash ? "Sure?" : "Empty") {
                        state.handleEmptyTrashTap()
                    }
                    .buttonStyle(
                        TrashActionPillStyle(
                            isConfirming: state.isConfirmingEmptyTrash,
                            confirmColor: Self.dangerColor
                        )
                    )
                    .disabled(!canEmpty)
                    .fixedSize()
                }
            }

            if let note = state.trashEmptyNote {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(AppPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(AppPalette.border)
        }
    }

    private var trashSubtitle: String {
        switch state.trashStatus {
        case .loading:
            return "…"
        case .needsAccess:
            return "Needs access"
        case .available(let bytes, _):
            return formattedSize(bytes)
        }
    }
}

private struct TrashActionPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let isConfirming: Bool
    let confirmColor: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.45))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(fillColor(isPressed: configuration.isPressed), in: Capsule())
    }

    private func fillColor(isPressed: Bool) -> Color {
        if isConfirming {
            return confirmColor.opacity(isPressed ? 0.85 : 1)
        }
        if !isEnabled {
            return AppPalette.surface
        }
        return isPressed ? Color.white.opacity(0.28) : AppPalette.selected
    }
}
