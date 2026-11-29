import SwiftUI

/// Transient error/info message shown at the bottom of the window (an Adw.Toast
/// equivalent for SwiftUI).
struct ToastView: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(.callout)
            .lineLimit(2)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .foregroundStyle(.primary)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 4, y: 2)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// Full-width warning strip (an AdwBanner equivalent).
struct BannerView: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.secondary)
            Text("Files may take more space than shown")
                .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.12))
    }
}
