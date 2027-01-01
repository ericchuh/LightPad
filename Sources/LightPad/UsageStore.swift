import Foundation

struct UsageRecord: Codable {
    var count: Int
    var lastLaunch: Date
}

final class UsageStore {
    private var records: [String: UsageRecord] = [:]
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.inklight.lightpad.usage", qos: .utility)

    init() {
        let supportDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let directory = supportDirectory.appendingPathComponent("LightPad", isDirectory: true)
        fileURL = directory.appendingPathComponent("usage.json")

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: UsageRecord].self, from: data) {
            records = decoded
        }
    }

    func boost(for id: String) -> Double {
        guard let record = records[id] else { return 0 }
        let hours = Date().timeIntervalSince(record.lastLaunch) / 3600
        let recency: Double
        switch hours {
        case ..<1:
            recency = 6
        case ..<24:
            recency = 4
        case ..<(24 * 7):
            recency = 2
        case ..<(24 * 30):
            recency = 0.8
        default:
            recency = 0
        }
        return min(Double(record.count), 20) * 0.6 + recency
    }

    func count(for id: String) -> Int {
        records[id]?.count ?? 0
    }

    func lastLaunch(for id: String) -> Date {
        records[id]?.lastLaunch ?? .distantPast
    }

    func record(_ id: String) {
        let previous = records[id] ?? UsageRecord(count: 0, lastLaunch: .distantPast)
        records[id] = UsageRecord(count: previous.count + 1, lastLaunch: Date())
        save()
    }

    private func save() {
        let snapshot = records
        let url = fileURL
        queue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        }
    }
}
