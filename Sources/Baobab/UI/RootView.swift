import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationStack(path: $model.path) {
            HomeView()
                .navigationDestination(for: AppModel.Route.self) { _ in
                    ResultsView()
                }
        }
        .dropDestination(for: URL.self) { urls, _ in
            if let url = urls.first {
                model.open(url: url)
            }
            return true
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(text: toast.text)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.toast)
        .task(id: model.toast) {
            if let toast = model.toast {
                try? await Task.sleep(for: .seconds(3.5))
                if model.toast == toast {
                    model.toast = nil
                }
            }
        }
        .sheet(isPresented: $model.showShortcuts) {
            ShortcutsView()
        }
        .sheet(isPresented: $model.showAbout) {
            AboutView()
        }
        .onChange(of: model.isBusy) { _, isBusy in
            AppKitShim.setBusyCursor(isBusy)
        }
        .onDisappear {
            AppKitShim.setBusyCursor(false)
        }
        .onAppear {
            // `baobab ~/Some/Folder` opens that folder directly.
            if let argument = CommandLine.arguments.dropFirst().first, !argument.isEmpty {
                model.open(url: URL(fileURLWithPath: argument))
            }

            // Attention handling after launch: raise (bare binaries only) or
            // bounce the Dock icon — see AppKitShim.attentionAfterLaunch for
            // why bundled launches must not self-activate.
            AppKitShim.attentionAfterLaunch()
        }
    }
}
