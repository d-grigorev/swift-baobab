import SwiftUI

/// A single row of the home page: icon, name, path, usage bar, free space.
struct LocationRowView: View {
    let location: Location

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: location.icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.name)
                            .font(.headline)
                            .lineLimit(1)
                        if !location.path.isEmpty && location.kind != .home {
                            Text(location.path)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(location.isRemote ? .tail : .head)
                        }
                    }

                    Spacer(minLength: 12)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(availableText)
                            .font(.subheadline)
                        if let total = location.volumeInfo?.total {
                            Text("\(Format.size(total)) Total")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let info = location.volumeInfo, let used = info.used, let total = info.total, total > 0 {
                    UsageBarView(used: used, total: total)
                        .padding(.top, 4)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var availableText: String {
        guard let info = location.volumeInfo else {
            return location.kind == .home ? "" : "Unknown"
        }
        if let available = info.available {
            return "\(Format.size(available)) Available"
        }
        if let used = info.used {
            return "\(Format.size(used)) Used"
        }
        return "Unknown"
    }
}

/// Capacity bar, with the critical color at 90% like baobab's level bar.
struct UsageBarView: View {
    let used: Int64
    let total: Int64

    private var fraction: Double {
        guard total > 0 else { return 0 }
        return min(max(Double(used) / Double(total), 0), 1)
    }

    private var color: Color {
        if fraction >= 0.9 { return .red }
        if fraction >= 0.75 { return .orange }
        return .green
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.18))
                Capsule()
                    .fill(color)
                    .frame(width: max(proxy.size.width * fraction, fraction > 0 ? 4 : 0))
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("\(Int(fraction * 100)) percent used")
    }
}
