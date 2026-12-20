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
