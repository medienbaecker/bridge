import AppKit
import BridgeCore
import Foundation

final class Neighbours {
    unowned let model: Model
    private var listeners: [String: Task<Void, Never>] = [:]
    private var search: Task<Void, Never>?
    private(set) var awake: Set<String> = []

    init(model: Model) { self.model = model }

    static let fixed = ProcessInfo.processInfo.environment["BRIDGE_NEIGHBOURS"]?.split(separator: " ").map(String.init)
    static let pause: Duration = Env.test ? .milliseconds(300) : .seconds(15)
    static let searchPause: Duration = Env.test ? .milliseconds(300) : .seconds(60)
    static let steady: TimeInterval = Env.test ? 1 : 5

    func start() {
        guard Self.fixed != nil || !Env.test else { return }
        search = Task { [weak self] in
            while !Task.isCancelled {
                let found = if let fixed = Self.fixed { fixed } else { await Tailnet.others() }
                if let found { self?.listen(to: Set(found)) }
                try? await Task.sleep(for: Self.searchPause)
            }
        }
    }

    func stop() {
        search?.cancel()
        for listener in listeners.values { listener.cancel() }
        listeners = [:]
        for address in awake { slept(address) }
    }

    private func listen(to addresses: Set<String>) {
        for address in Set(listeners.keys).subtracting(addresses) {
            listeners.removeValue(forKey: address)?.cancel()
            slept(address)
        }
        for address in addresses.subtracting(listeners.keys) {
            listeners[address] = Task { [weak self] in
                while !Task.isCancelled {
                    let began = Date()
                    try? await self?.follow(address)
                    if Task.isCancelled { return }
                    if Date().timeIntervalSince(began) > Self.steady, self?.awake.contains(address) == true { continue }
                    self?.slept(address)
                    try? await Task.sleep(for: Self.pause)
                }
            }
        }
    }

    private func follow(_ address: String) async throws {
        guard let events = URL(string: address + "/events?client=\(UUID().uuidString)") else { return }
        var request = URLRequest(url: events)
        request.timeoutInterval = 50
        let (lines, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        try await fetch(address)
        for try await line in lines.lines where line.hasPrefix("data:") { try await fetch(address) }
    }

    struct Shared: Decodable {
        struct Page: Decodable {
            let page: String
            let title: String
            let presented: Date
            let sent: Bool
        }
        let owner: String
        let pages: [Page]
    }

    private func fetch(_ address: String) async throws {
        guard let list = URL(string: address + "/list.json") else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let shared = try decoder.decode(Shared.self, from: await URLSession.shared.data(from: list).0)
        try Task.checkCancellation()
        let woke = awake.insert(address).inserted
        model.show(shared, from: address)
        if woke { reload(address) }
    }

    private func slept(_ address: String) {
        guard awake.remove(address) != nil else { return }
        reload(address)
    }

    private func reload(_ address: String) {
        for (location, page) in model.pages where location.hasPrefix(address + "/p/") { page.load() }
        model.onChange()
    }

    func isAwake(_ location: String) -> Bool { awake.contains { location.hasPrefix($0 + "/p/") } }
}

extension Model {
    static let personPrefix = "person:"

    func show(_ shared: Neighbours.Shared, from address: String) {
        let prefix = address + "/p"
        let before = listing
        var arrived: [String] = []
        let offered = Dictionary(shared.pages.filter { $0.page.hasPrefix("/") }.map { (prefix + WebServer.url($0.page), $0) }, uniquingKeysWith: { first, _ in first })
        for location in listing.bridges.map(\.location) where location.hasPrefix(prefix + "/") && offered[location] == nil { forget(location) }
        for (location, page) in offered {
            if listing.entry(location) == nil {
                var entry = BridgeEntry(location: location, project: Self.personPrefix + shared.owner, session: "", at: page.presented)
                entry.unread = !page.sent
                listing.bridges.append(entry)
                arrived.append(location)
            }
            listing.update(location) { entry in
                if page.presented > entry.presentedAt { entry.unread = true; entry.crossed = false; entry.presentedAt = page.presented }
                entry.person = shared.owner
                entry.project = Self.personPrefix + shared.owner
                entry.title = page.title
                entry.answered = page.sent
            }
        }
        guard listing != before else { return }
        changed()
        if !Env.test, !NSApp.isActive { for location in arrived where listing.entry(location)?.unread == true { Notify.shared(listing.entry(location)) } }
    }
}
