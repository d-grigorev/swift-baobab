import SwiftUI

struct MenuCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()
            Button("Scan Folder…") {
                model.showFolderImporter = true
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(model.isBusy)

            Button("Rescan Current Location") {
                model.rescan()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.session == nil || model.isBusy)

            Divider()

            Button("Clear Recent List") {
                model.recents.clear()
            }
            .disabled(model.recents.entries.isEmpty)
        }

        CommandGroup(replacing: .appInfo) {
            Button("About Disk Usage Analyzer") {
                model.showAbout = true
            }
        }

        CommandMenu("Chart") {
            Button("Rings Chart") {
                model.chartKind = .rings
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("Treemap Chart") {
                model.chartKind = .treemap
            }
            .keyboardShortcut("2", modifiers: .command)

            Divider()

            Button("Zoom In") {
                model.session?.zoomIn()
            }
            .keyboardShortcut("=", modifiers: .command)
            .disabled(!(model.session?.isFinished ?? false))

            Button("Zoom Out") {
                model.session?.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(!(model.session?.isFinished ?? false))
        }

        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") {
                model.showShortcuts = true
            }
            .keyboardShortcut("/", modifiers: .command)
        }
    }
}
