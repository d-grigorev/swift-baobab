import Foundation

/// A row on the home page ("Devices & Locations").
struct Location: Identifiable, Hashable {
    enum Kind: Hashable {
        case home
        case mainVolume
        case volume(URL)
        case folder(URL)
    }

    let kind: Kind
    let name: String
    let path: String
    let url: URL
    /// SF Symbol name used as the row icon.
    let icon: String
    let isRemote: Bool
    let volumeInfo: VolumeInfo?

    var id: Kind { kind }

    init(kind: Kind, name: String, path: String, url: URL, icon: String, isRemote: Bool = false, volumeInfo: VolumeInfo? = nil) {
        self.kind = kind
        self.name = name
        self.path = path
        self.url = url
        self.icon = icon
        self.isRemote = isRemote
        self.volumeInfo = volumeInfo
    }

    static func homeFolder() -> Location {
        let url = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        return Location(kind: .home, name: "Home", path: url.path, url: url, icon: "folder")
    }

    static func mainVolume() -> Location {
        let url = URL(fileURLWithPath: "/", isDirectory: true)
        let info = VolumeInfo(url: url)
        return Location(
            kind: .mainVolume,
            name: info.name ?? "Macintosh HD",
            path: url.path,
            url: url,
            icon: "internaldrive",
            volumeInfo: info
        )
    }

    static func volume(_ url: URL, name: String, info: VolumeInfo, isRemote: Bool) -> Location {
        Location(
            kind: .volume(url),
            name: name,
            path: url.path,
            url: url,
            icon: isRemote ? "network" : "externaldrive",
            isRemote: isRemote,
            volumeInfo: info
        )
    }

    static func folder(_ url: URL) -> Location {
        let path = url.standardizedFileURL.path
        let name = path == "/" ? "/" : (url.lastPathComponent.isEmpty ? path : url.lastPathComponent)
        return Location(kind: .folder(url), name: name, path: path, url: url, icon: "folder")
    }
}

/// Capacity numbers for a volume row.
struct VolumeInfo: Hashable {
    let name: String?
    let total: Int64?
    let available: Int64?

    init(name: String? = nil, total: Int64? = nil, available: Int64? = nil) {
        self.name = name
        self.total = total
        self.available = available
    }

    init(url: URL) {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey
        ]
        if let values = try? url.resourceValues(forKeys: keys) {
            self.init(
                name: values.volumeName,
                total: values.volumeTotalCapacity.map { Int64($0) },
                available: Self.availableCapacity(values)
            )
        } else {
            self.init()
        }
    }

    private static func availableCapacity(_ values: URLResourceValues) -> Int64? {
        if let important = values.volumeAvailableCapacityForImportantUsage {
            return important
        }
        if let plain = values.volumeAvailableCapacity {
            return Int64(plain)
        }
        return nil
    }

    var used: Int64? {
        guard let total, let available else { return nil }
        return max(total - available, 0)
    }
}

enum VolumeProvider {
    static func locations() -> [Location] {
        var result: [Location] = [.homeFolder(), .mainVolume()]

        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey
        ]

        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys),
            options: [.skipHiddenVolumes]
        ) ?? []

        for url in urls {
            let path = url.standardizedFileURL.path
            // Skip macOS's synthesized system volumes; "/" already covers the data volume.
            if path == "/" || path.hasPrefix("/System/Volumes") {
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            let isRemote = values.volumeIsLocal == false
            let info = VolumeInfo(
                name: values.volumeName,
                total: values.volumeTotalCapacity.map { Int64($0) },
                available: Self.available(values)
            )
            let name = values.volumeName ?? url.lastPathComponent
            result.append(.volume(url, name: name, info: info, isRemote: isRemote))
        }

        return result
    }

    private static func available(_ values: URLResourceValues) -> Int64? {
        if let important = values.volumeAvailableCapacityForImportantUsage {
            return important
        }
        if let plain = values.volumeAvailableCapacity {
            return Int64(plain)
        }
        return nil
    }

    static func locations(splitRemote: Bool = true) -> (local: [Location], remote: [Location]) {
        let all = locations()
        guard splitRemote else { return (all, []) }
        return (all.filter { !$0.isRemote }, all.filter { $0.isRemote })
    }
}
