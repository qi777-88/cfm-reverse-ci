import Foundation

struct FlowRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var app: String = ""
    var scheme: String = ""
    var host: String = ""
    var method: String = ""
    var path: String = ""
    var bytes: Int = 0
    var ts: Date = Date()
    var snippet: String = ""
}

struct DataAccount: Codable, Identifiable, Hashable {
    var id = UUID()
    var createdAt = Date()
    var name: String
    var account: String?
    var password: String?
    var token: String?
    var link: String?
    var server: String?
    var raw: String
}

enum SharedStore {
    static let groupID = "group.com.qingzhou.dataengineering"

    static var container: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var flowLog: URL { container.appendingPathComponent("flows.jsonl") }

    private static let accountsKey = "qz.accounts.v1"

    static func loadAccounts() -> [DataAccount] {
        guard let d = UserDefaults.standard.data(forKey: accountsKey),
              let a = try? JSONDecoder().decode([DataAccount].self, from: d) else { return [] }
        return a
    }

    static func saveAccounts(_ accounts: [DataAccount]) {
        if let d = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(d, forKey: accountsKey)
        }
    }

    static func loadFlows() -> [FlowRecord] {
        guard let text = try? String(contentsOf: flowLog, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { line in
            try? dec.decode(FlowRecord.self, from: Data(line.utf8))
        }
    }

    static func appendFlow(_ r: FlowRecord) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(r), let line = String(data: d, encoding: .utf8) else { return }
        let data = Data((line + "\n").utf8)
        if !FileManager.default.fileExists(atPath: flowLog.path) {
            FileManager.default.createFile(atPath: flowLog.path, contents: nil)
        }
        if let h = try? FileHandle(forWritingTo: flowLog) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        }
    }

    static func clearFlows() {
        try? FileManager.default.removeItem(at: flowLog)
    }
}
