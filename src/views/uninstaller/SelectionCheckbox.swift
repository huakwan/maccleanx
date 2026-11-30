import SwiftUI

struct SelectionCheckbox: View {
    enum State {
        case unchecked, mixed, checked

        var symbol: String? {
            switch self {
            case .unchecked: nil
            case .mixed: "minus"
            case .checked: "checkmark"
            }
        }
    }

    let state: State
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(.white.opacity(0.16))
            .frame(width: 14, height: 14)
            .overlay {
                if let symbol = state.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .accessibilityHidden(true)
    }
}

struct SelectionCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                SelectionCheckbox(state: configuration.isOn ? .checked : .unchecked)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(configuration).toggleStyle(.checkbox)
        }
    }
}
