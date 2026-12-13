import WebKit
import UniformTypeIdentifiers

final class LocalFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "bridge-file"

    static func register(in config: WKWebViewConfiguration) {
        let secure = NSSelectorFromString("_registerURLSchemeAsSecure:")
        if config.processPool.responds(to: secure) { config.processPool.perform(secure, with: scheme) }
    }

    let folder: String
    private var allowed: Set<String> = []

    init(folder: String) { self.folder = folder }

    func allow(_ path: String) { allowed.insert(path) }

    func serves(_ path: String) -> Bool { allowed.contains(path) || path.hasPrefix(folder + "/") }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, serves(url.path), let part = Self.read(url.path, range: task.request.value(forHTTPHeaderField: "Range")) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        var headers = ["Content-Type": type, "Access-Control-Allow-Origin": "*", "Content-Length": String(part.body.count)]
        headers.merge(part.headers) { _, range in range }
        task.didReceive(HTTPURLResponse(url: url, statusCode: part.range == nil ? 200 : 206, httpVersion: nil, headerFields: headers)!)
        task.didReceive(part.body)
        task.didFinish()
    }

    nonisolated static func read(_ path: String, range header: String?) -> (body: Data, range: ClosedRange<Int>?, headers: [String: String])? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int,
              let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let range = range(header, of: size) else {
            return ((try? handle.readToEnd()) ?? Data(), nil, ["Accept-Ranges": "bytes"])
        }
        try? handle.seek(toOffset: UInt64(range.lowerBound))
        let body = (try? handle.read(upToCount: range.count)) ?? Data()
        return (body, range, ["Accept-Ranges": "bytes", "Content-Range": "bytes \(range.lowerBound)-\(range.upperBound)/\(size)"])
    }

    nonisolated static func range(_ header: String?, of count: Int) -> ClosedRange<Int>? {
        guard let header, header.hasPrefix("bytes="), count > 0 else { return nil }
        let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty, let suffix = Int(parts[1]), suffix > 0 { return max(0, count - suffix)...(count - 1) }
        guard let start = Int(parts[0]), start < count else { return nil }
        let end = min(Int(parts[1]) ?? count - 1, count - 1)
        return start <= end ? start...end : nil
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    func rewrite(_ html: String, url: (String) -> String = LocalFiles.url) -> String {
        let regex = try! NSRegularExpression(pattern: #"(\b(?:src|href|poster)\s*=\s*)(["'])([^"']*)\2"#, options: .caseInsensitive)
        var out = html
        for m in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let lead = Range(m.range(at: 1), in: html), let quote = Range(m.range(at: 2), in: html),
                  let value = Range(m.range(at: 3), in: html), let (path, rest) = local(String(html[value])) else { continue }
            out.replaceSubrange(Range(m.range, in: out)!, with: html[lead] + html[quote] + url(path) + rest + html[quote])
        }
        return out
    }

    nonisolated static func url(_ path: String) -> String {
        var url = URLComponents()
        url.scheme = scheme
        url.host = ""
        url.path = path
        return url.string ?? scheme + "://" + path
    }

    private func local(_ value: String) -> (path: String, rest: String)? {
        let cut = value.firstIndex { $0 == "?" || $0 == "#" } ?? value.endIndex
        let given = String(value[..<cut]), rest = String(value[cut...])
        let path: String
        if given.hasPrefix("file://") {
            path = String(given.dropFirst("file://".count)).removingPercentEncoding ?? ""
        } else if given.hasPrefix("/"), !given.hasPrefix("//") {
            path = given
        } else if !given.isEmpty, !given.contains(":"), !given.hasPrefix("//") {
            path = URL(fileURLWithPath: folder).appendingPathComponent(given).standardizedFileURL.path
        } else {
            return nil
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        allowed.insert(path)
        return (path, rest)
    }
}
