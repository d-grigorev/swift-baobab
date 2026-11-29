import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    private let version = "1.0"

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .padding(.top, 8)

            VStack(spacing: 4) {
                Text("Disk Usage Analyzer")
                    .font(.title2.bold())
                Text("Version \(version)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Text("A SwiftUI implementation of GNOME Baobab: scan folders and volumes to see where your disk space goes, with a rings chart, a treemap and a sortable file tree.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Divider()

            VStack(spacing: 6) {
                Text("Inspired by the original Baobab by Fabio Marzocca, Paolo Borelli, Benoît Dejean, Ryan Lortie, Stefano Facchini and the Igalia contributors.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)

                Link("apps.gnome.org/Baobab", destination: URL(string: "https://apps.gnome.org/Baobab/")!)
                    .font(.callout)

                Text("Licensed under the GNU General Public License v2.0.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 440)
    }
}

/// Help ▸ Keyboard Shortcuts.
struct ShortcutsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("General") {
                shortcut("Scan Folder…", "⌘ O")
                shortcut("Rescan Current Location", "⌘ R")
                shortcut("Show Preferences", "⌘ ,")
                shortcut("Show Keyboard Shortcuts", "⌘ /")
                shortcut("Quit", "⌘ Q")
            }

            Section("Navigation") {
                shortcut("Go to Parent Folder", "⌥ ↑")
                shortcut("Expand Selected Folder", "→")
                shortcut("Collapse Selected Folder / Select Parent", "←")
                shortcut("Open Folder in Chart", "Click the folder in the list or chart")
                shortcut("Re-root or Go Up in Chart", "Click a chart segment (center disc goes up)")
                shortcut("Chart Context Menu", "Control-Click / Right-Click")
            }

            Section("Charts") {
                shortcut("Rings Chart", "⌘ 1")
                shortcut("Treemap Chart", "⌘ 2")
                shortcut("Zoom In", "⌘ =")
                shortcut("Zoom Out", "⌘ -")
                shortcut("Zoom", "Pinch on the trackpad")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
        .navigationTitle("Keyboard Shortcuts")
    }

    private func shortcut(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys)
                .font(.callout.monospaced())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(.secondary)
        }
    }
}
