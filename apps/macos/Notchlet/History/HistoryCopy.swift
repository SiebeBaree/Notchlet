import Foundation

/// Pinned to en_US: the pane is too small for locale-sized numbers and the
/// dollar sign is the unit.
nonisolated enum HistoryCopy {
    private static let locale = Locale(identifier: "en_US")

    /// "412", "9.8K", "412K", "41.3M", "120M", "1.2B".
    ///
    /// Rounding happens at K precision first and the unit promotes whenever the
    /// rounded count reaches 1000, so no value can ever read "1000K" or "1000M".
    static func tokens(_ count: Int) -> String {
        let value = Double(count)
        if value < 1000 {
            return String(count)
        }
        let kRounded = (value / 1000).rounded()
        if kRounded < 1000 {
            return value < 10000 ? scaled(value / 1000, "K") : "\(Int(kRounded))K"
        }
        let mRounded = (value / 1_000_000).rounded()
        if mRounded < 1000 {
            return value < 100_000_000 ? scaled(value / 1_000_000, "M") : "\(Int(mRounded))M"
        }
        return scaled(value / 1_000_000_000, "B")
    }

    /// One decimal, dropped when it is zero: "9.8K", "10K".
    private static func scaled(_ value: Double, _ unit: String) -> String {
        let rounded = (value * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return text + unit
    }

    /// "$0.04", "$4.21", "$118.40", "$1,204".
    static func cost(_ dollars: Double) -> String {
        if dollars < 0.005, dollars > 0 {
            return "<$0.01"
        }
        let digits = dollars < 1000 ? 2 : 0
        return "$" + dollars.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    /// "Wed, Aug 12".
    static func dayTitle(_ day: DayKey, calendar: Calendar) -> String {
        day.start(in: calendar).formatted(style(calendar).weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "Aug 12".
    static func shortDay(_ day: DayKey, calendar: Calendar) -> String {
        day.start(in: calendar).formatted(style(calendar).day().month(.abbreviated))
    }

    /// "Aug 12, 2026".
    static func fullDay(_ day: DayKey, calendar: Calendar) -> String {
        day.start(in: calendar).formatted(style(calendar).day().month(.abbreviated).year())
    }

    /// "Aug 2026".
    static func monthYear(_ day: DayKey, calendar: Calendar) -> String {
        day.start(in: calendar).formatted(style(calendar).month(.abbreviated).year())
    }

    /// "August".
    static func monthName(_ day: DayKey, calendar: Calendar) -> String {
        day.start(in: calendar).formatted(style(calendar).month(.wide))
    }

    /// In the calendar's own time zone so midnight stays on its day.
    private static func style(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(
            date: .omitted,
            time: .omitted,
            locale: locale,
            calendar: calendar,
            timeZone: calendar.timeZone
        )
    }

    /// "Cost at API prices · gpt-5.7 not priced".
    static func footer(unpricedModels: [String]) -> String {
        (["Cost at API prices"] + caveats(unpricedModels: unpricedModels)).joined(separator: " · ")
    }

    /// Why other Macs are missing from the sums.
    static func macProblem(_ problem: MacFolder.Problem) -> String {
        switch problem {
        case .noICloudDrive: "Turn on iCloud Drive to count your other Macs"
        case .denied: "Allow iCloud Drive for Notchlet in Privacy and Security, Files and Folders"
        case .failed: "Could not reach iCloud Drive"
        case let .outdated(name): "Update Notchlet to count \(name)"
        }
    }

    /// What could not be priced.
    static func caveats(unpricedModels: [String]) -> [String] {
        switch unpricedModels.count {
        case 0:
            []
        case 1:
            ["\(unpricedModels[0]) not priced"]
        case 2:
            ["\(unpricedModels[0]) and \(unpricedModels[1]) not priced"]
        default:
            ["\(unpricedModels[0]) and \(unpricedModels.count - 1) more not priced"]
        }
    }
}
