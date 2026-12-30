import Foundation

public struct Person: Codable, Equatable, Sendable {
    public var name: String
    public var colour: Int
    public var answers: [String: JSONValue] = [:]
    public var sentAt: Date?
    public var collectedAt: Date?
    public var seen: [String]?

    public init(name: String, colour: Int) { self.name = name; self.colour = colour }

    public var waitsForAgent: Bool {
        guard let sentAt else { return false }
        return collectedAt.map { sentAt > $0 } ?? true
    }

    public static func firstName(_ header: String?, login: String) -> String {
        let name = decoded(header ?? "").split { $0.isWhitespace }.first.map { String($0.filter { !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }.prefix(40)) } ?? ""
        return name.isEmpty ? String(login.prefix { $0 != "@" }) : name
    }

    public static func decoded(_ header: String) -> String {
        let regex = try! NSRegularExpression(pattern: #"=\?utf-8\?([qb])\?([^?]*)\?="#, options: .caseInsensitive)
        var out = header.replacingOccurrences(of: #"\?=\s+=\?"#, with: "?==?", options: .regularExpression)
        for match in regex.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            guard let whole = Range(match.range, in: out), let form = Range(match.range(at: 1), in: out), let body = Range(match.range(at: 2), in: out) else { continue }
            let text = String(out[body])
            let plain = out[form].lowercased() == "b"
                ? Data(base64Encoded: text).map { String(decoding: $0, as: UTF8.self) }
                : text.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "=", with: "%").removingPercentEncoding
            out.replaceSubrange(whole, with: plain ?? text)
        }
        return out
    }
}
