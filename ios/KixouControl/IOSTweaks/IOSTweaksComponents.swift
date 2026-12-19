import SwiftUI

// MARK: - Shared small views for the Tweaks iOS module

/// Tinted inline notice used for warnings, hints and results.
struct KITNotice: View {
    let text: String
    var tone: KixouTone = .orange
    var icon: String = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(tone.color)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tone.color.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tone.color.opacity(0.24), lineWidth: 1)
        )
    }
}

/// Label + value row in the Aurora style.
struct KITInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .multilineTextAlignment(.trailing)
                .lineLimit(3)
        }
        .frame(minHeight: 28)
    }
}

/// Dark monospaced text field matching the glass cards.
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
            .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 14))
            .foregroundStyle(KixouTheme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(KixouTheme.cardRaised.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            )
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
                        withAnimation(.snappy(duration: 0.2)) { selection = option.tag }
                    } label: {
                        Text(option.title)
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(active ? KixouTheme.onAccent : KixouTheme.secondary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background {
                                if active {
                                    Capsule().fill(KixouTheme.accentGradient)
                                } else {
                                    Capsule().fill(KixouTheme.cardRaised.opacity(0.85))
                                }
                            }
                            .overlay(
                                Capsule().strokeBorder(active ? Color.white.opacity(0.2) : KixouTheme.stroke, lineWidth: 1)
                            )
                    }
                    .buttonStyle(KixouPressStyle())
                }
            }
            .padding(.vertical, 2)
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

/// Full-width tinted action row used inside `Menu` or cards.
struct KITMenuButton: View {
    let title: String
    let icon: String
    var tone: KixouTone = .neutral
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tone == .neutral ? KixouTheme.secondary : tone.color)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(tone == .red ? KixouTheme.red : KixouTheme.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(KixouTheme.cardRaised.opacity(0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            )
        }
        .buttonStyle(KixouPressStyle())
    }
}
