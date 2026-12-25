import Foundation

/// Where one provider's past usage comes from: its logs on disk.
nonisolated protocol UsageHistorySource: Sendable {
    /// Every request that may fall on or after `since`, in any order; nil
    /// asks for everything. Older events may come along, the ingestor
    /// ignores what it has sealed.
    func events(since: Date?) async throws -> [UsageEvent]
    /// The chats in the logs the last `events` read. A nil `since` also
    /// brings back the ones only something else than the logs still knows.
    func chats(since: Date?) async throws -> [ChatLog]
    var revision: UInt64? { get async }
    func discardEvents(before date: Date) async
    /// For a CLI that logs which plan it ran on, in any order.
    func plans() async -> [LoggedPlan]
}

nonisolated struct LoggedPlan: Equatable, Sendable {
    let date: Date
    let plan: UsagePlan
}

nonisolated extension UsageHistorySource {
    func chats(since: Date?) async throws -> [ChatLog] { [] }
    var revision: UInt64? { get async { nil } }
    func discardEvents(before date: Date) async {}
    func plans() async -> [LoggedPlan] { [] }
}

/// One line of a JSONL log, with a per-file state carried between lines.
nonisolated protocol LogLineParser: Sendable {
    associatedtype State: Sendable
    static var initialState: State { get }
    /// The raw bytes without the newline. Nil for a line without usage.
    static func parse(_ line: Data, state: inout State) -> UsageEvent?
    /// What someone or the agent said in the line, after `parse` read it.
    static func message(in line: Data, state: State) -> ChatMessage?
}

nonisolated extension LogLineParser {
    static func message(in line: Data, state: State) -> ChatMessage? { nil }
}

/// A tree of JSONL logs read through one parser. Every file is remembered
/// by size and modification date with its events and parser state, so a
/// file that grew is read from where the last read stopped and one that
/// shrank from the start. Files older than `since` are skipped by their
/// modification date alone. At most four files parse at a time.
actor LogDirectoryReader<Parser: LogLineParser> {
    private struct Cached {
        var size: UInt64
        var modified: Date
        /// Just past the last complete line read.
        var offset: UInt64
        var state: Parser.State
        var events: [UsageEvent]
        var messages: [ChatMessage]
    }

    private nonisolated static var parallelism: Int { 4 }

    private let roots: [URL]
    /// Only files with this exact name, when a CLI keeps other JSONL beside its log.
    private let fileName: String?
    private var cache: [String: Cached] = [:]
    private(set) var revision: UInt64 = 0
    private var retainedSince: Date?

    init(roots: [URL], fileName: String? = nil) {
        self.roots = roots
        self.fileName = fileName
    }

    func events(since: Date?) async throws -> [UsageEvent] {
        try Task.checkCancellation()
        let files = LogFiles.list(under: roots, withExtension: "jsonl", modifiedSince: since)
            .filter { fileName == nil || $0.url.lastPathComponent == fileName }
        try Task.checkCancellation()
        var kept: [String: Cached] = [:]
        var jobs: [(url: URL, from: Cached)] = []
        for file in files {
            let cached = cache[file.url.path]
            if let cached, cached.size == file.size, cached.modified == file.modified {
                kept[file.url.path] = cached
                continue
            }
            var from = Cached(
                size: file.size, modified: file.modified, offset: 0, state: Parser.initialState, events: [],
                messages: []
            )
            if let cached, file.size > cached.size, file.size >= cached.offset {
                from.offset = cached.offset
                from.state = cached.state
                from.events = cached.events
                from.messages = cached.messages
            }
            jobs.append((file.url, from))
        }

        try await withThrowingTaskGroup(of: (String, Cached).self) { group in
            var pending = jobs[...]
            func startNext() {
                guard let job = pending.popFirst() else { return }
                let cutoff = retainedSince
                group.addTask(priority: .utility) { try (
                    job.url.path,
                    Self.parse(job.url, from: job.from, since: cutoff)
                ) }
            }
            for _ in 0 ..< Self.parallelism {
                startNext()
            }
            for try await (path, cached) in group {
                kept[path] = cached
                try Task.checkCancellation()
                startNext()
            }
        }

        try Task.checkCancellation()
        if !jobs.isEmpty || Set(cache.keys) != Set(kept.keys) {
            revision &+= 1
        }
        cache = kept
        return kept.values.flatMap(\.events)
    }

    /// Of the files the last `events` read.
    var chats: [ChatLog] {
        cache.values.map { ChatLog(messages: $0.messages, requests: $0.events.map(\.timestamp)) }
    }

    func discardEvents(before date: Date) {
        retainedSince = max(retainedSince ?? date, date)
        for path in cache.keys {
            cache[path]?.events.removeAll { $0.timestamp < date }
            cache[path]?.messages.removeAll { $0.date < date }
        }
    }

    private nonisolated static func parse(_ url: URL, from: Cached, since: Date?) throws -> Cached {
        var cached = from
        let since = since ?? .distantPast
        cached.offset = try LineReader.forEachLine(in: url, from: from.offset) { line in
            if let event = Parser.parse(line, state: &cached.state), event.timestamp >= since {
                cached.events.append(event)
            }
            if let message = Parser.message(in: line, state: cached.state), message.date >= since {
                cached.messages.append(message)
            }
        }
        return cached
    }
}

/// Streams a file line by line from a byte offset. Hands back the offset just
/// past the last newline, so a partial trailing line the CLI is still writing
/// is left for the next read. Memory stays at the longest line. Copy a line to
/// keep it, see `PageBuffer`.
nonisolated enum LineReader {
    @discardableResult
    static func forEachLine(
        in url: URL, from offset: UInt64, limit: Int = .max, _ body: (Data) -> Void
    ) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var consumed = offset
        var left = limit
        var buffer = PageBuffer()
        while left > 0 {
            var searchedUntil = buffer.count
            guard try buffer.read(from: handle, at: consumed + UInt64(buffer.count)) > 0 else { break }
            try Task.checkCancellation()
            var lineStart = 0
            while left > 0, let newline = buffer.indexOfNewline(from: searchedUntil) {
                try Task.checkCancellation()
                body(buffer[lineStart ..< newline])
                lineStart = newline + 1
                searchedUntil = lineStart
                left -= 1
            }
            buffer.removeFirst(lineStart)
            consumed += UInt64(lineStart)
        }
        return consumed
    }
}

/// Text that tells whether a line is worth decoding. Looked for by its least
/// common byte, which `memchr` skips to: `Data.range(of:)` takes up to ten
/// times as long, and this runs over every byte of every log.
nonisolated struct LineMarker: Sendable {
    /// What logs are full of, most common first.
    private static let common = Array(#"" etaonisrldcupmhf,\.gybwvk/0123456789:"#.utf8)

    private let text: [UInt8]
    private let rarest: Int

    init(_ text: String) {
        let text = Array(text.utf8)
        self.text = text
        let ranks = text.map { Self.common.firstIndex(of: $0) ?? Self.common.count }
        rarest = ranks.firstIndex(of: ranks.max() ?? 0) ?? 0
    }

    func isIn(_ line: Data) -> Bool {
        line.withUnsafeBytes { line in
            text.withUnsafeBytes { text in
                guard let base = line.baseAddress, let marker = text.baseAddress else { return false }
                let end = line.count - text.count + rarest + 1
                var start = rarest
                while start < end, let found = memchr(base + start, Int32(text[rarest]), end - start) {
                    if memcmp(found - rarest, marker, text.count) == 0 {
                        return true
                    }
                    start = UnsafeRawPointer(found) - base + 1
                }
                return false
            }
        }
    }
}
