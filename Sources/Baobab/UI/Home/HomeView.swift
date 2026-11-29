import SwiftUI
import UniformTypeIdentifiers

/// "Devices & Locations" home page.
struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Tracked read: re-evaluates when the (visible-only) volume timer ticks.
        let _ = model.volumeTick

        return Group {
            let locations = VolumeProvider.locations()
            let local = locations.filter { !$0.isRemote }
            let remote = locations.filter { $0.isRemote }

            List {
                Section("This Device") {
                    ForEach(local) { location in
                        locationRow(location)
                    }
                }

                if !remote.isEmpty {
                    Section("Remote Locations") {
                        ForEach(remote) { location in
                            locationRow(location)
                        }
                    }
                }

                if !model.recents.entries.isEmpty {
                    Section {
                        ForEach(model.recents.entries) { entry in
                            locationRow(.folder(entry.url))
                        }
                    } header: {
                        HStack {
                            Text("Recent Locations")
                            Spacer()
                            Button("Clear Recent List") {
                                model.recents.clear()
                            }
                            .buttonStyle(.link)
                            .font(.callout)
                        }
                    }
                }
            }
            .listStyle(.bordered)
        }
        .onAppear { model.startVolumeRefresh() }
        .onDisappear { model.stopVolumeRefresh() }
        .navigationTitle("Devices & Locations")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showFolderImporter = true
                } label: {
                    Label("Scan Folder…", systemImage: "folder.badge.magnifyingglass")
                }
                .help("Scan Folder…")
                .disabled(model.isBusy)
            }
        }
        .fileImporter(
            isPresented: $model.showFolderImporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.open(url: url)
            }
        }
    }

    @ViewBuilder
    private func locationRow(_ location: Location) -> some View {
        Button {
            model.startScan(location: location)
        } label: {
            LocationRowView(location: location)
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
    }
}
