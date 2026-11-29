import Foundation
import Observation
import SwiftUI

enum ChartKind: String, CaseIterable, Identifiable {
    case rings
    case treemap

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rings: "Rings Chart"
        case .treemap: "Treemap Chart"
        }
    }

    var systemImage: String {
        switch self {
        case .rings: "circle.circle"
        case .treemap: "square.grid.3x3"
        }
    }
}

struct ToastData: Identifiable, Equatable {
    let id = UUID()
    let text: String

    static func == (lhs: ToastData, rhs: ToastData) -> Bool { lhs.id == rhs.id }
}

@MainActor
@Observable
final class AppModel {
    enum Route: Hashable {
        case results
    }

    var path: [Route] = []
    var session: ScanSession?
    var toast: ToastData?

    var showFolderImporter = false
    var showShortcuts = false
    var showAbout = false

    var chartKind: ChartKind {
        didSet { UserDefaults.standard.set(chartKind.rawValue, forKey: "chartKind") }
    }

    let recents = RecentStore()
    let exclusions = ExclusionsStore()

    var isBusy: Bool { session?.isScanning ?? false }

    init() {
        let stored = UserDefaults.standard.string(forKey: "chartKind") ?? ""
        chartKind = ChartKind(rawValue: stored) ?? .rings
    }

    // MARK: - Scanning

    func startScan(location: Location) {
        guard !isBusy else { return }

        let session = ScanSession(
            location: location,
            options: DirectoryScanner.Options(excludedPaths: exclusions.asSet),
            onFailure: { [weak self] message in
                self?.scanFailed(message: message)
            }
        )
        self.session = session
        recents.add(url: location.url)
        ScanNotifications.requestAuthorization()

        if path.last != .results {
            path.append(.results)
        }
        session.start()
    }

    func open(url: URL) {
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        guard isDirectory else {
            showToast("“\(url.lastPathComponent)” is not a valid folder")
            return
        }
        startScan(location: .folder(url))
    }

    func rescan() {
        session?.rescan()
    }

    private func scanFailed(message: String) {
        showToast(message)
        if path.last == .results {
            path.removeLast()
        }
    }

    /// Called when the results view goes away (back button or failure).
    func leaveResults() {
        guard session != nil else { return }
        session?.cancel()
        session = nil
        if path.last == .results {
            path.removeLast()
        }
    }

    func showToast(_ text: String) {
        toast = ToastData(text: text)
    }

    // MARK: - Home page volume refresh

    /// Bumped by the timer below; read by HomeView to re-read volume usage.
    /// The timer only runs while the home page is actually on screen — a
    /// TimelineView kept ticking (and rebuilding the whole location list)
    /// even when pushed behind the results page.
    var volumeTick = 0
    @ObservationIgnored private var volumeTimer: Timer?

    func startVolumeRefresh() {
        guard volumeTimer == nil else { return }
        volumeTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.volumeTick += 1
            }
        }
    }

    func stopVolumeRefresh() {
        volumeTimer?.invalidate()
        volumeTimer = nil
    }
}
