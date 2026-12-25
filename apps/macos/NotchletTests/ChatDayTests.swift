import Foundation
@testable import Notchlet
import Testing

struct ChatDayTests {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ iso: String) -> Date { TestSupport.date(iso) }

    private func prompt(_ text: String, _ iso: String) -> ChatMessage {
        .prompt([text], at: date(iso))
    }

    @Test(arguments: [
        (ChatWord.please, ["please", "Pls fix", "plz?", "PLEASE!!", "pleaseee", "plese"], 1),
        (.please, ["pleased to hear", "src/please.ts", "--please", "displease"], 0),
        (.thanks, ["thanks", "Thank you", "thankyou", "ty!", "thx", "tnx", "tysm", "thanks a lot, bye"], 1),
        (.thanks, ["thanks to the cache it is fast", "pretty", "try", "tx"], 0),
        (.fuck, ["fuck", "fucking hell", "fck", "FCKING", "wtf", "motherfucker", "fuuuck", "f*ck", "stfu"], 1),
        (.fuck, ["fork it", "fucntion", "func", "luck"], 0),
        (.shit, ["bullshit", "shitty", "shiiit"], 1),
        (.ass, ["dumbass", "asshole"], 1),
        (.ass, ["pass", "class", "assert"], 0),
        (.damn, ["goddamn", "dammit"], 1),
        (.sorry, ["Sorry about that.", "I'm sorry", "My apologies", "I apologize"], 1),
        (.sorry, [#"The page says "Sorry"."#, "`sorry` is a key", "sorrysorry"], 0),
    ])
    func countsEverySpelling(word: ChatWord, texts: [String], count: Int) {
        for text in texts {
            #expect(word.count(in: text) == count, "\(text)")
        }
    }

    @Test func onlyWhatSomeoneTypedIsAPrompt() {
        for text in [
            "<command-name>/usage</command-name>", "Delegated task node: please", " \n",
            String(repeating: "log ", count: 401),
        ] {
            #expect(prompt(text, "2026-12-01T10:00:00Z").kind == .automatic)
        }

        let typed = ChatMessage.prompt([
            "<ide_opened_file>please.ts</ide_opened_file>",
            #"fix this pls <pasted_content id="1">please please</pasted_content id="1">"#,
        ], at: .now)
        #expect(typed.kind == .prompt(words: 3))
        #expect(typed.said == [.please: 1])

        // The patterns take seconds on a word this long.
        #expect(prompt("pls \(String(repeating: "f", count: 20000))", "2026-12-01T10:00:00Z").said == [.please: 1])
    }

    /// Resuming a chat copies it to a new file, sometimes with other spaces.
    @Test func aCopiedChatCountsOnce() throws {
        let messages = try [
            prompt("wtf is this", "2026-12-01T04:59:00Z"), prompt("thanks", "2026-12-01T05:00:00Z"),
            .stop(at: date("2026-12-01T05:01:00Z")),
            #require(ChatMessage.reply(["I'm sorry.\n> sorry, wrote someone else"], at: date("2026-12-01T05:02:00Z"))),
        ]
        let copy = messages + [
            prompt("wtf  is this", "2026-12-01T06:00:00Z"),
            prompt("thanks", "2026-12-02T05:00:00Z"),
        ]

        let days = ChatDay.days([ChatLog(messages: messages), ChatLog(messages: copy)], calendar: utc)

        #expect(days == [
            ChatDay(day: TestSupport.day("2026-12-01"), prompts: [1, 3], nightPrompts: 1, stops: 1,
                    said: [.fuck: 1, .thanks: 1, .sorry: 1]),
            ChatDay(day: TestSupport.day("2026-12-02"), prompts: [1], said: [.thanks: 1]),
        ])
        #expect(try JSONDecoder().decode([ChatDay].self, from: JSONEncoder().encode(days)) == days)
    }

    @Test func countsTheAgentsThatWorkAtTheSameMoment() throws {
        func requests(_ times: String...) -> [Date] { times.map { date("2026-12-01T\($0):00Z") } }
        // Away between 10:10 and 10:30, and waiting for a tool to report
        // until 10:40.
        let main = ChatLog(
            messages: [prompt("go", "2026-12-01T10:00:00Z"), .automatic(at: date("2026-12-01T10:40:00Z"))],
            requests: requests("10:05", "10:10", "10:30", "10:35", "10:42")
        )
        let first = ChatLog(messages: [], requests: requests("10:06", "10:09")),
            second = ChatLog(messages: [], requests: requests("10:08", "10:14")),
            late = ChatLog(messages: [], requests: requests("10:20", "10:25"))

        let day = try #require(ChatDay.days([main, first, second, late, main], calendar: utc).first)

        #expect(day.agentsAtOnce == 3)
        #expect(day.minutesWorked == 10 + 5 + 2 + 3 + 6 + 5)
    }
}
