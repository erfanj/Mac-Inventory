import Foundation

/// How long ago something was last changed.
///
/// The names fit for the moment of the scan, and that's the moment to compare dates with. Otherwise nothing in a saved
/// scan would be new any more.
public enum FileAge: UInt8, CaseIterable, Sendable, Identifiable {
    case week, month, year, twoYears, fiveYears, older
    /// There's no date, or none that makes sense.
    case unknown

    public var id: Self { self }

    public var title: String {
        switch self {
        case .week: "Last 7 Days"
        case .month: "Last 30 Days"
        case .year: "Last 12 Months"
        case .twoYears: "1 to 2 Years Ago"
        case .fiveYears: "2 to 5 Years Ago"
        case .older: "Over 5 Years Ago"
        case .unknown: "No Date"
        }
    }

    /// - Parameters:
    ///   - modified: Seconds since 1970, or 0 if there's no date.
    ///   - now: The moment from which it's seen, also in seconds since 1970.
    public init(modified: UInt32, at now: UInt32) {
        guard let days = Self.days(since: modified, at: now) else {
            self = .unknown
            return
        }
        switch days {
        case ..<7: self = .week
        case ..<30: self = .month
        case ..<365: self = .year
        case ..<(2 * 365): self = .twoYears
        case ..<(5 * 365 + 1): self = .fiveYears
        default: self = .older
        }
    }

    /// Returns nil if there's no date. Some clocks are wrong, so dates can be in the future. Such a file is at least new.
    static func days(since modified: UInt32, at now: UInt32) -> Int? {
        modified == 0 ? nil : now > modified ? Int(now - modified) / (24 * 60 * 60) : 0
    }
}

extension Date {
    /// Seconds since 1970, the way a `FileTree` stores dates.
    public var treeSeconds: UInt32 {
        let seconds = timeIntervalSince1970
        return seconds > 0 ? UInt32(min(seconds, Double(UInt32.max))) : 0
    }
}
