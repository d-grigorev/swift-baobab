import Foundation

/// Text formatting, ported from baobab's `format_size`, `format_items` and
/// `format_time_approximate`.
enum Format {
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func items(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    static func files(_ count: Int) -> String {
        count == 1 ? "1 file" : "\(count.formatted()) files"
    }

    static func directories(_ count: Int) -> String {
        count == 1 ? "1 directory" : "\(count.formatted()) directories"
    }

    static func percent(_ fraction: Double) -> String {
        // Clamped: a child can never exceed its parent, but mid-scan rounding
        // and stale totals after a trash should never render >100%.
        String(format: "%6.2f%%", min(max(fraction, 0), 1) * 100)
    }

    static func modified(_ date: Date?) -> String {
        guard let date else { return "Unknown" }
        let seconds = Date().timeIntervalSince(date)
        let day: TimeInterval = 86_400

        if seconds < day {
            return "Today"
        }
        if seconds < 31 * day {
            let days = Int(seconds / day)
            return days == 1 ? "1 day" : "\(days) days"
        }
        if seconds < 365 * day {
            let months = Int(seconds / (31 * day))
            return months <= 1 ? "1 month" : "\(months) months"
        }
        let years = Int(seconds / (365 * day))
        return years == 1 ? "1 year" : "\(years) years"
    }
}
