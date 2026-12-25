import Foundation

/// When Notchlet asks to play the year: from December 29, the first time the
/// Mac is used after ten, and one last time on January 1.
nonisolated struct YearQuestion: Equatable, Sendable {
    /// What was asked before, kept across launches.
    struct Memory: Equatable, Sendable {
        /// The year of the last first question.
        var askedYear = 0
        /// The last year that needs no more questions, because it was
        /// played or asked about twice.
        var doneYear = 0
    }

    static let hour = 10
    /// Of December. Not only the 31st, when many Macs stay closed.
    private static let firstDay = 29

    let year: Int
    let isLast: Bool

    static func due(at date: Date, memory: Memory, calendar: Calendar) -> YearQuestion? {
        guard calendar.component(.hour, from: date) >= hour else { return nil }
        let day = DayKey(date, calendar: calendar)
        let question: YearQuestion
        switch (day.month, day.day) {
        case (12, firstDay...): question = YearQuestion(year: day.year, isLast: false)
        case (1, 1): question = YearQuestion(year: day.year - 1, isLast: true)
        default: return nil
        }
        guard memory.doneYear < question.year, question.isLast || memory.askedYear < question.year else { return nil }
        return question
    }

    /// `date` itself while a question is due.
    static func next(after date: Date, memory: Memory, calendar: Calendar) -> Date? {
        if due(at: date, memory: memory, calendar: calendar) != nil {
            return date
        }
        let year = DayKey(date, calendar: calendar).year
        let lastDays = (firstDay ... 31).map { (year, 12, $0) }
        return ([(year, 1, 1)] + lastDays + [(year + 1, 1, 1), (year + 1, 12, firstDay)]).lazy
            .compactMap { calendar.date(from: DateComponents(year: $0, month: $1, day: $2, hour: hour)) }
            .first { $0 > date && due(at: $0, memory: memory, calendar: calendar) != nil }
    }

    /// The year the historic view offers to play, from the first question
    /// through the January after it.
    static func offeredYear(on day: DayKey) -> Int? {
        switch (day.month, day.day) {
        case (12, firstDay...): day.year
        case (1, _): day.year - 1
        default: nil
        }
    }
}
