import Foundation
import Observation

struct Scope: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let count: Int
    var pages: [String]

    var isProject: Bool { id.hasPrefix("project:") }
}

struct Entry: Decodable, Identifiable, Hashable {
    let page: String
    let title: String
    var state: String
    let agent: Int
    let project: String
    let presented: Date

    var id: String { page }
    var crossed: Bool { state == "crossed" }
}

@Observable final class Library {
    enum Reach { case loading, ready, asleep, closed }

    struct Undo: Equatable {
        let label: String
        let page: String
        let path: String
        let body: [String: Bool]
    }

    let server: URL
    private(set) var scopes: [Scope] = []
    private(set) var entries: [String: Entry] = [:]
    private(set) var reach = Reach.loading
    var undo: Undo?
    private let client = UUID().uuidString
    private let cache = URL.cachesDirectory.appending(path: "list.json")
    private static let decoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init(server: URL) {
        self.server = server
        if let data = try? Data(contentsOf: cache), let list = try? Self.decoder.decode(List.self, from: data) { take(list) }
    }

    private struct List: Decodable {
        let pages: [Entry]
        let scopes: [Scope]
    }

    private func take(_ list: List) {
        entries = Dictionary(list.pages.map { ($0.page, $0) }, uniquingKeysWith: { first, _ in first })
        scopes = list.scopes
    }

    func pages(in scope: Scope?) -> [Entry] {
        (scope?.pages ?? []).compactMap { entries[$0] }.filter { scope?.id != "waiting" || !$0.crossed }
    }

    func url(of entry: Entry) -> URL? {
        ("/p" + entry.page).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { URL(string: $0, relativeTo: server)?.absoluteURL }
    }

    func load() async {
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: server.appending(path: "list.json"), cachePolicy: .reloadIgnoringLocalCacheData))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (502...504).contains(status) { reach = .closed; return }
            take(try Self.decoder.decode(List.self, from: data))
            reach = .ready
            try? data.write(to: cache)
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled { reach = .asleep }
        }
    }

    func listen() async {
        var components = URLComponents(url: server.appending(path: "events"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "page", value: ""), URLQueryItem(name: "client", value: client)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 60
        while !Task.isCancelled {
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                if (response as? HTTPURLResponse)?.statusCode == 200 {
                    await load()
                    for try await line in bytes.lines where line.hasPrefix("data:") { await load() }
                }
            } catch {}
            if Task.isCancelled { return }
            await load()
            try? await Task.sleep(for: .seconds(reach == .ready ? 1 : 10))
        }
    }

    func cross(_ entry: Entry) {
        let crossed = !entry.crossed
        entries[entry.page]?.state = crossed ? "crossed" : "read"
        undo = Undo(label: crossed ? "Crossed off" : "Uncrossed", page: entry.page, path: "cross", body: ["crossed": !crossed])
        post("cross", ["page": entry.page, "crossed": crossed])
    }

    func read(_ entry: Entry) {
        guard entry.state == "unread" else { return }
        entries[entry.page]?.state = "read"
        post("read", ["page": entry.page])
    }

    func remove(_ entry: Entry) {
        for index in scopes.indices { scopes[index].pages.removeAll { $0 == entry.page } }
        undo = Undo(label: "Removed", page: entry.page, path: "restore", body: [:])
        post("remove", ["page": entry.page])
    }

    func revert() {
        guard let undo else { return }
        self.undo = nil
        var body: [String: Any] = ["page": undo.page]
        for (key, value) in undo.body { body[key] = value }
        post(undo.path, body)
    }

    private func post(_ path: String, _ body: [String: Any]) {
        var request = URLRequest(url: server.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        Task {
            _ = try? await URLSession.shared.data(for: request)
            await load()
        }
    }
}
