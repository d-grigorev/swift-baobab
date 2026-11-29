import Foundation
import Observation

struct RecentEntry: Codable, Hashable, Identifiable {
    let path: String
    let date: Date

    var id: String { path }

    var url: URL { URL(fileURLWithPath: path) }
}

/// Recently scanned folders (baobab keeps these in `GtkRecentManager`).
@Observable
final class RecentStore {
    static let maxEntries = 5

    private static let defaultsKey = "recentLocations"

    private(set) var entries: [RecentEntry] = []

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([RecentEntry].self, from: data) {
            entries = decoded
        }
    }

    func contains(url: URL) -> Bool {
        entries.contains { $0.path == url.standardizedFileURL.path }
    }

    func add(url: URL) {
        let path = url.standardizedFileURL.path
        entries.removeAll { $0.path == path }
        entries.insert(RecentEntry(path: path, date: Date()), at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// The "Locations to Ignore" preferences list.
@Observable
final class ExclusionsStore {
    private static let defaultsKey = "excludedLocations"

    private(set) var paths: [String] = []

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        paths = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    }

    func add(url: URL) {
        add(path: url.standardizedFileURL.path)
    }

    func add(path: String) {
        guard !path.isEmpty, !paths.contains(path) else { return }
        paths.append(path)
        paths.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        save()
    }

    func remove(path: String) {
        paths.removeAll { $0 == path }
        save()
    }

    func contains(path: String) -> Bool {
        paths.contains(path)
    }

    var asSet: Set<String> { Set(paths) }

    private func save() {
        defaults.set(paths, forKey: Self.defaultsKey)
    }
}
