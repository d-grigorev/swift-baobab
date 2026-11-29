import SwiftUI
import UniformTypeIdentifiers

/// Settings window: the "Locations to Ignore" list.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model

    @State private var showImporter = false

    var body: some View {
        Form {
            Section {
                if model.exclusions.paths.isEmpty {
                    Text("No locations are currently ignored.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.exclusions.paths, id: \.self) { path in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.minus")
                                .foregroundStyle(.secondary)
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(path)
                            Spacer()
                            Button {
                                model.exclusions.remove(path: path)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .help("Remove from the ignore list")
                        }
                    }
                }

                Button {
                    showImporter = true
                } label: {
                    Label("Add Location…", systemImage: "plus")
                }
            } header: {
                Text("Locations to Ignore")
            } footer: {
                Text("Folders in this list are shown in scans but never searched; they are skipped completely.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 440)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.exclusions.add(url: url)
            }
        }
        .navigationTitle("Preferences")
    }
}
