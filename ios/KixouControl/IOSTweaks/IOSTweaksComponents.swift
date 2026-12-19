import SwiftUI

// MARK: - Shared small views for the Tweaks iOS module

/// Quiet inline notice used for warnings, hints and results.
struct KITNotice: View {
    let text: String
    var tone: KixouTone = .orange
    var icon: String = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(tone.color)
            Text(text)
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Label + value row, native Settings style.
struct KITInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .multilineTextAlignment(.trailing)
                .lineLimit(3)
        }
        .frame(minHeight: 28)
    }
}

/// Text field styled for the grouped system background.
struct KITTextField: View {
    let placeholder: String
    @Binding var text: String
    var lineLimit: ClosedRange<Int> = 1...1
    var monospaced = true

    var body: some View {
        TextField(placeholder, text: $text, axis: lineLimit.upperBound > 1 ? .vertical : .horizontal)
            .lineLimit(lineLimit)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(monospaced ? .system(.body, design: .monospaced) : .body)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Scrollable chip selector used for capability categories.
struct KITCategoryChips<T: Hashable>: View {
    let options: [(title: String, tag: T)]
    @Binding var selection: T

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    let active = option.tag == selection
                    Button {
                        KixouHaptics.tap()
                        selection = option.tag
                    } label: {
                        Text(option.title)
                            .font(.subheadline)
                            .fontWeight(active ? .semibold : .regular)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(active ? KixouTheme.accent : KixouTheme.secondary)
                }
            }
        }
    }
}

/// Alert bound to an optional message string; dismiss clears it.
extension View {
    func kitAlert(_ title: String, message: Binding<String?>, confirmTitle: String = "OK") -> some View {
        alert(title, isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button(confirmTitle, role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// Action row used inside `Menu` or native sections.
struct KITMenuButton: View {
    let title: String
    let icon: String
    var tone: KixouTone = .neutral
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(tone == .red ? KixouTheme.red : KixouTheme.text)
        }
    }
}
