import Foundation

/// A provider's public status page. Asked once after a refresh failed, to
/// tell an outage from a problem on this Mac, and never otherwise.
nonisolated struct StatusPage: Sendable {
    let url: URL
    /// The parts of the provider its CLI needs. Anything else can be down
    /// without anyone in a terminal noticing.
    let components: Set<String>

    static let claude = StatusPage(
        url: URL(string: "https://status.claude.com")!,
        components: ["Claude API (api.anthropic.com)", "Claude Code"]
    )
    static let openAI = StatusPage(
        url: URL(string: "https://status.openai.com")!,
        components: ["Codex API", "CLI"]
    )

    @concurrent
    func reportsOutage() async -> Bool {
        var request = URLRequest(url: url.appending(path: "api/v2/summary.json"))
        request.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return false }
        return reportsOutage(in: data)
    }

    /// "Degraded performance" does not count: requests still get through.
    func reportsOutage(in summary: Data) -> Bool {
        struct Summary: Decodable {
            struct Component: Decodable {
                var name: String
                var status: String
            }

            var components: [Component]
        }
        guard let summary = try? JSONDecoder().decode(Summary.self, from: summary) else { return false }
        return summary.components.contains {
            components.contains($0.name) && ["partial_outage", "major_outage"].contains($0.status)
        }
    }
}
