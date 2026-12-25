import Foundation

/// When Notchlet asks to play the year: from December 29, the first time the
/// Mac is used after ten, and one last time in January. Whoever only updates
/// in January gets just the last one.
nonisolated struct YearQuestion: Equatable, Sendable {
    /// What was asked before, kept across launches.
    struct Memory: Equatable, Sendable {
        /// The year of the last first question.
        var askedYear = 0
        /// The last year that needs no more questions, because it was
        /// played or asked about for the last time.
        var doneYear = 0
    }

    static let hour = 10
    /// Of December. Not only the 31st, when many Macs stay closed.
    private static let firstDay = 29

    let year: Int
    let isLast: Bool

    static func due(at date: Date, memory: Memory, calendar: Calendar) -> YearQuestion? {
        let day = DayKey(date, calendar: calendar)
        guard calendar.component(.hour, from: date) >= hour, let year = offeredYear(on: day), memory.doneYear < year
        else { return nil }
        let isLast = day.month == 1
        return isLast || memory.askedYear < year ? YearQuestion(year: year, isLast: isLast) : nil
    }

    /// `date` itself while a question is due.
    static func next(after date: Date, memory: Memory, calendar: Calendar) -> Date? {
        if due(at: date, memory: memory, calendar: calendar) != nil {
            return date
        }
        let today = DayKey(date, calendar: calendar), year = today.year
        return [(year, today.month, today.day), (year, 12, firstDay), (year + 1, 1, 1), (year + 1, 12, firstDay)].lazy
            .compactMap { calendar.date(from: DateComponents(year: $0, month: $1, day: $2, hour: hour)) }
            .first { $0 > date && due(at: $0, memory: memory, calendar: calendar) != nil }
    }

    /// The year there is to play, which the historic view offers all along.
    static func offeredYear(on day: DayKey) -> Int? {
        switch (day.month, day.day) {
        case (12, firstDay...): day.year
        case (1, _): day.year - 1
        default: nil
        }
    }
}
