import Foundation
import IOKit
import SystemConfiguration

/// What one Mac shares with the others: daily totals, how often a few words
/// were said and the Mac's name, never a prompt, path, project or account id.
/// Each Mac writes only its own file, so there is never anything to merge on
/// disk.
nonisolated struct MacFile: Codable, Equatable, Sendable {
    static let currentVersion = 1

    struct Row: Codable, Hashable, Sendable {
        var day: DayKey
        /// The provider's kind: "codex" for every Codex account.
        var provider: String
        /// `ProviderAccount.key`. Folder paths differ from Mac to Mac, the
        /// login does not.
        var account: String?
        var model: String?
        var requests: Int
        var tokens: TokenCount
        var reportedCost: Double?
    }

    var version = Self.currentVersion
    /// From the hardware, so a Mac set up from another one's backup still
    /// writes its own file.
    var mac: String
    var name: String
    var rows: [Row]
    /// Of every provider. Nil from a Mac whose Notchlet does not count them.
    var chats: [ChatDay]?
}

/// A provider on this Mac, as other Macs' rows are filed under it.
nonisolated struct LocalProvider: Equatable, Sendable {
    let id: String
    let kind: String
    let account: String?
}

/// Another Mac's rows, filed under this Mac's providers.
nonisolated struct OtherMac: Equatable, Sendable {
    let mac: String
    let name: String
    let rows: [DailyUsage]
    var chats: [ChatDay] = []
}

nonisolated enum OtherMacs {
    /// The oldest day anything can show: Your 2026 still plays on January
    /// 31 and goes back to the first day of the year before.
    static let sharedDays = 366 + 30

    static func rows(_ rows: [DailyUsage], of provider: LocalProvider) -> [MacFile.Row] {
        UsageRollup.withoutProjects(rows).map { row in
            MacFile.Row(
                day: row.day, provider: provider.kind, account: provider.account, model: row.model,
                requests: row.requests, tokens: row.tokens, reportedCost: row.reportedCost
            )
        }
    }

    /// A row goes to the account signed in to the same login here, else to
    /// the provider's first account, whose id is the kind. A row or a day of
    /// chats equal to one already counted is the same usage reached twice
    /// (a Mac set up from another one's backup, or logs synced between
    /// Macs) and counts once.
    static func merge(_ files: [MacFile], mine: MacFile, providers: [LocalProvider]) -> [OtherMac] {
        var counted = Set(mine.rows), countedChats = Set(mine.chats ?? [])
        return files.sorted { $0.mac < $1.mac }.compactMap { file in
            let rows = file.rows.filter { counted.insert($0).inserted }.map { row in
                let match = row.account.flatMap { key in
                    providers.first { $0.kind == row.provider && $0.account == key }
                }
                return DailyUsage(
                    day: row.day, providerID: match?.id ?? row.provider, model: row.model,
                    requests: row.requests, tokens: row.tokens, reportedCost: row.reportedCost
                )
            }
            let chats = (file.chats ?? []).filter { countedChats.insert($0).inserted }
            return rows.isEmpty ? nil : OtherMac(mac: file.mac, name: file.name, rows: rows, chats: chats)
        }
    }
}

/// `iCloud Drive/Notchlet`, one `<mac>.json` per Mac. Plain reads: since
/// macOS 14, iCloud Drive downloads a file that Optimize Mac Storage
/// evicted when it is read.
nonisolated struct MacFolder: Sendable {
    static let iCloudDrive = MacFolder(
        directory: FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Mobile Documents/com~apple~CloudDocs/Notchlet")
    )

    enum Problem: Error, Equatable, Sendable {
        case noICloudDrive
        case denied
        case failed
        /// The named Mac runs a newer Notchlet, whose file this one cannot
        /// read.
        case outdated(String)
    }

    struct Exchange: Equatable, Sendable {
        /// Every other Mac's file that read.
        var files: [MacFile] = []
        /// Every other Mac with a file, read or not: one that did not read
        /// keeps its last good copy, one whose file is gone is dropped.
        var macs: Set<String> = []
        var outdated: [String] = []
    }

    let directory: URL

    /// Writes this Mac's file unless it already says the same, then reads
    /// every other Mac's. Names like `<mac> 2.json`, the copies iCloud makes
    /// of a conflict, are skipped.
    @concurrent
    func exchange(_ mine: MacFile) async throws(Problem) -> Exchange {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.deletingLastPathComponent().path) else {
            throw .noICloudDrive
        }
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(mine)
            let url = directory.appending(path: "\(mine.mac).json")
            if (try? Data(contentsOf: url)) != data {
                try data.write(to: url, options: .atomic)
            }
        } catch let error as CocoaError where [.fileWriteNoPermission, .fileReadNoPermission].contains(error.code) {
            throw .denied
        } catch {
            throw .failed
        }

        struct Header: Decodable {
            var version: Int
            var mac: String
            var name: String
        }

        var exchange = Exchange()
        let names = (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names.sorted() where name.hasSuffix(".json") {
            let mac = String(name.dropLast(".json".count))
            guard mac != mine.mac, !mac.contains(" ") else { continue }
            exchange.macs.insert(mac)
            guard let data = try? Data(contentsOf: directory.appending(path: name)),
                  let header = try? JSONDecoder().decode(Header.self, from: data), header.mac == mac
            else { continue }
            if header.version > MacFile.currentVersion {
                exchange.outdated.append(header.name)
            } else if let file = try? JSONDecoder().decode(MacFile.self, from: data) {
                exchange.files.append(file)
            }
        }
        return exchange
    }
}

/// The Mac this runs on, as its file names it.
nonisolated enum ThisMac {
    /// A salted hash of the hardware UUID, which a backup or Migration
    /// Assistant does not carry to another Mac the way they carry
    /// UserDefaults.
    static let id: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        return AccountFolders.hashPrefix("notchlet-mac:\(uuid ?? ProcessInfo.processInfo.hostName)")
    }()

    /// The name in Sharing settings, read each time since it can change.
    static var name: String {
        SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
    }
}
