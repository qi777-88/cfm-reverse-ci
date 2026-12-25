import Foundation

enum DataAccountParser {
    static let patterns: [(String, String)] = [
        ("account",  "(?:账号|帐号|account|user(?:name)?)\\s*[:：=]\\s*([A-Za-z0-9_@.\\-]{3,40})"),
        ("password", "(?:密码|password|pwd|pass)\\s*[:：=]\\s*([^\\s,;，；]{4,64})"),
        ("token",    "(?:token|ticket|session|sid)\\s*[:：=]\\s*([A-Za-z0-9._~\\-/]{8,256})"),
        ("link",     "[A-Za-z][A-Za-z0-9+.-]{1,15}://[^\\s\"'<>]+"),
        ("server",   "(?:区服|server|zone)\\s*[:：=]\\s*([^\\s,;，；]{1,32})")
    ]

    static func parse(_ text: String) -> [DataAccount] {
        var out: [DataAccount] = []
        var seen = Set<String>()
        let blocks = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for block in blocks {
            var fields: [String: String] = [:]
            for (key, pat) in patterns {
                guard let r = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                      let m = r.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                      m.numberOfRanges > 1,
                      let rng = Range(m.range(at: 1), in: block) else { continue }
                fields[key] = String(block[rng])
            }
            guard !fields.isEmpty, seen.insert(block).inserted else { continue }
            out.append(DataAccount(
                name: fields["account"] ?? fields["link"] ?? "数据号 \(out.count + 1)",
                account: fields["account"], password: fields["password"],
                token: fields["token"], link: fields["link"],
                server: fields["server"], raw: block))
        }
        return out
    }

    static func exportJSON(_ accounts: [DataAccount]) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(accounts), let s = String(data: d, encoding: .utf8) else { return "[]" }
        return s
    }
}
