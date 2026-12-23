import BridgeCore
import Foundation

struct Visitor: Equatable {
    let login: String
    let name: String

    enum Caller: Equatable {
        case owner
        case visitor(Visitor)
        case unknown
    }

    static func caller(_ headers: [String: String], owner: String?) -> Caller {
        let forwarded = headers["x-forwarded-for"] != nil || headers["x-forwarded-host"] != nil || (headers["host"] ?? "").hasSuffix(".ts.net:\(Tailnet.https)")
        guard forwarded else { return .owner }
        guard let login = headers["tailscale-user-login"], !login.isEmpty, let owner else { return .unknown }
        return login == owner ? .owner : .visitor(Visitor(login: login, name: Person.firstName(headers["tailscale-user-name"], login: login)))
    }
}

enum ShownFiles {
    static func quotes(_ path: String, encoded: String, in script: String) -> Bool {
        ["\"", "'", "`"].contains { quote in [path, encoded].contains { script.contains(quote + $0 + quote) } }
    }

    static func paths(in html: String, folder: String, kind: Kind) -> Set<String> {
        var found = references(in: html)
        if kind == .md || kind == .mail {
            let text = html.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            found.formUnion(references(in: text))
            each(#"!\[[^\]]*\]\(\s*<?([^)\s>]+)"#, in: text) { found.insert($0) }
        }
        return Set(found.compactMap { path($0, in: folder) })
    }

    private static func path(_ reference: String, in folder: String) -> String? {
        let bare = String(reference.prefix { $0 != "?" && $0 != "#" })
        let given = bare.hasPrefix("file://") ? String(bare.dropFirst("file://".count)) : bare
        guard !given.isEmpty, !given.hasPrefix("//"), given.hasPrefix("/") || !given.contains(":") else { return nil }
        let plain = given.removingPercentEncoding ?? given
        return (plain.hasPrefix("/") ? URL(fileURLWithPath: plain) : URL(fileURLWithPath: folder).appendingPathComponent(plain)).standardizedFileURL.path
    }

    private static func each(_ pattern: String, in text: String, _ body: (String) -> Void) {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let range = Range(match.range(at: match.numberOfRanges - 1), in: text) { body(String(text[range])) }
        }
    }

    private static func references(in html: String) -> Set<String> {
        var found: Set<String> = []
        let media = #"<(?:img|video|audio|source|track|script|iframe|embed)\b[^>]*?\s"#
        for name in ["src", "poster"] {
            each(media + name + #"\s*=\s*(["'])(.*?)\1"#, in: html) { found.insert($0) }
            each(media + name + #"\s*=\s*([^\s"'>]+)"#, in: html) { found.insert($0) }
        }
        each(media + #"srcset\s*=\s*(["'])(.*?)\1"#, in: html) { set in
            for candidate in set.split(separator: ",") { if let first = candidate.split(whereSeparator: \.isWhitespace).first { found.insert(String(first)) } }
        }
        each(#"<(?:link|image|feImage|use)(?=\s)[^>]*?\s(?:xlink:)?href\s*=\s*(["'])(.*?)\1"#, in: html) { found.insert($0) }
        func styles(_ css: String) { each(#"url\(\s*(["']?)([^"')]+)\1\s*\)"#, in: css) { found.insert($0) } }
        each(#"<style\b[^>]*>(.*?)</style>"#, in: html, styles)
        each(#"<[^>]*\sstyle\s*=\s*"([^"]*)""#, in: html, styles)
        return found
    }
}
