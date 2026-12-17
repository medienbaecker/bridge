import Foundation
import Network
import UniformTypeIdentifiers
import BridgeCore

final class WebServer {
    static let messages: Set<String> = ["ready", "shape", "record", "propose", "send", "pin", "note", "size", "error"]

    static let web = Bundle.module.url(forResource: "web", withExtension: nil)!

    static let script = Data((try! String(contentsOf: web.appendingPathComponent("remote.js"), encoding: .utf8) + "\n" + Page.runtime).utf8)

    static let listTemplate = try! String(contentsOf: web.appendingPathComponent("list.html"), encoding: .utf8)

    static let shell: [String: (file: String, type: String)] = [
        "/sw.js": ("sw.js", "text/javascript; charset=utf-8"),
        "/manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json"),
        "/bridge/phone.css": ("phone.css", "text/css; charset=utf-8"),
        "/bridge/icon.png": ("icon.png", "image/png"),
    ]

    static let version = String(UUID().uuidString.prefix(8))

    static func caching(_ request: Request) -> [String: String] {
        request.query["v"] == version ? ["Cache-Control": "public, max-age=31536000, immutable"] : [:]
    }

    static let app = """
    <link class="bridge-remote" rel="manifest" href="/manifest.webmanifest">
    <link class="bridge-remote" rel="apple-touch-icon" href="/bridge/icon.png?v=\(version)">
    <meta class="bridge-remote" name="apple-mobile-web-app-capable" content="yes">
    <meta class="bridge-remote" name="apple-mobile-web-app-status-bar-style" content="black-translucent">
    <link class="bridge-remote" rel="stylesheet" href="/bridge/phone.css?v=\(version)">
    """

    struct Stream {
        let page: String
        let client: String
        let connection: NWConnection
    }

    struct Source {
        let folders: [String]
        var text: String
    }

    static let ready = Notification.Name("WebServerReady")

    unowned let model: Model
    private(set) var port: UInt16?
    private(set) var tailnet: Tailnet.State?
    private var listener: NWListener?
    private var streams: [Stream] = []
    private var sources: [String: Source] = [:]
    private var heartbeat: Timer?
    private var listed = ""
    private var removed: [String: (entry: BridgeEntry, files: [(from: URL, to: URL)])] = [:]

    init(model: Model) {
        self.model = model
    }

    var held: Set<String> { Set(streams.map(\.page)).subtracting([""]) }

    func start() {
        listen(on: Settings.servePort)
        listed = listSignature()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
    }

    private func listen(on wanted: UInt16?) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: wanted.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { return }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.listener === listener else { return }
                switch state {
                case .ready:
                    let stale = Settings.servedPort
                    self.port = listener.port?.rawValue
                    Settings.servedPort = self.port
                    NotificationCenter.default.post(name: Self.ready, object: self)
                    if let port = self.port, !Env.test { self.join(port, replacing: stale) }
                case .failed where wanted != nil && !Env.test:
                    listener.cancel()
                    self.listen(on: nil)
                default:
                    break
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private static var tailnetWork: Task<Void, Never>?

    private func join(_ port: UInt16, replacing stale: UInt16?) {
        let previous = Self.tailnetWork
        Self.tailnetWork = Task {
            await previous?.value
            tailnet = await Tailnet.serve(port, replacing: stale)
            NotificationCenter.default.post(name: Self.ready, object: self)
        }
    }

    func stop() {
        if let port, !Env.test {
            let previous = Self.tailnetWork
            Self.tailnetWork = Task {
                await previous?.value
                await Tailnet.stop(port)
            }
        }
        listener?.cancel()
        listener = nil
        heartbeat?.invalidate()
        for stream in streams { stream.connection.cancel() }
        streams = []
        sources = [:]
    }

    // MARK: Pushing to the phones

    func tell(_ location: String, _ code: String, _ arguments: [String: Any], except client: String? = nil) {
        let targets = streams.filter { $0.page == location && $0.client != client }
        let message: [String: Any] = ["code": code, "args": arguments]
        guard !targets.isEmpty, JSONSerialization.isValidJSONObject(message), let json = try? JSONSerialization.data(withJSONObject: message) else { return }
        let event = Data("data: ".utf8) + json + Data("\n\n".utf8)
        for stream in targets { stream.connection.send(content: event, completion: .contentProcessed { _ in }) }
    }

    func rewritten(_ page: Page, from previous: Data?) {
        guard streams.contains(where: { $0.page == page.location }) else { return }
        let local = LocalFiles(folder: Self.folder(of: page.location))
        let html = local.rewrite(source(page, page.lastContent), url: Self.url)
        sources[page.location]?.text = html
        tell(page.location, "const result = await __bridge.patch(html, previous); if (!result || result.reload) location.reload();",
             ["html": html, "previous": local.rewrite(source(page, previous), url: Self.url)])
    }

    func reload(_ location: String) {
        tell(location, "location.reload();", [:])
    }

    func listChanged() {
        let signature = listSignature()
        guard signature != listed else { return }
        listed = signature
        tell("", "", [:])
    }

    private func beat() {
        for stream in streams { stream.connection.send(content: Data(": \n\n".utf8), completion: .contentProcessed { _ in }) }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buffer = buffer
                if let data { buffer.append(data) }
                if let request = Request(buffer) { self.route(request, connection); return }
                if done || error != nil || buffer.count > 32 << 20 { connection.cancel(); return }
                self.read(connection, buffer)
            }
        }
    }

    private func route(_ request: Request, _ connection: NWConnection) {
        let host = request.headers["host"] ?? ""
        guard let port, ["localhost:\(port)", "127.0.0.1:\(port)"].contains(host) || host.hasSuffix(".ts.net:\(Tailnet.https)") else {
            return respond(connection, 421, "text/plain", Data("Misdirected request".utf8))
        }
        switch (request.method, request.path) {
        case ("GET", "/"):
            respond(connection, 200, "text/html; charset=utf-8", Data(listDocument().utf8))
        case ("GET", "/list.json"):
            respond(connection, 200, "application/json", Data(JSON.string(listData(), pretty: false).utf8))
        case ("GET", "/bridge/runtime.js"):
            respond(connection, 200, "text/javascript; charset=utf-8", Self.script, headers: Self.caching(request))
        case ("GET", let path) where Self.shell[path] != nil:
            let (name, type) = Self.shell[path]!
            respond(connection, 200, type, (try? Data(contentsOf: Self.web.appendingPathComponent(name))) ?? Data(), headers: Self.caching(request))
        case ("GET", "/bridge/pele.js"):
            respond(connection, 200, "text/javascript; charset=utf-8", Data(Page.pele.utf8), headers: Self.caching(request))
        case ("GET", "/events"):
            open(request, connection)
        case ("POST", "/message"):
            message(request, connection)
        case ("POST", "/cross"):
            cross(request, connection)
        case ("POST", "/read"):
            markRead(request, connection)
        case ("POST", "/remove"):
            remove(request, connection)
        case ("POST", "/restore"):
            restore(request, connection)
        case ("GET", let path) where path.hasPrefix("/p/"):
            page(String(path.dropFirst(2)), request, connection)
        case ("GET", let path):
            file(path, request, connection)
        default:
            respond(connection, 400, "text/plain", Data("Bad request".utf8))
        }
    }

    private func respond(_ connection: NWConnection, _ status: Int, _ type: String, _ body: Data, headers: [String: String] = [:]) {
        let reasons = [200: "OK", 206: "Partial Content", 302: "Found", 400: "Bad Request", 404: "Not Found", 421: "Misdirected Request"]
        var head = "HTTP/1.1 \(status) \(reasons[status] ?? "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in headers.merging(["Cache-Control": "no-store"], uniquingKeysWith: { mine, _ in mine }) { head += "\(name): \(value)\r\n" }
        connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: Routes

    private func open(_ request: Request, _ connection: NWConnection) {
        guard let client = request.query["client"] else { return respond(connection, 400, "text/plain", Data("No client".utf8)) }
        let location = request.query["page"] ?? ""
        guard location.isEmpty || served(location) else { return respond(connection, 400, "text/plain", Data("Not served".utf8)) }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        streams.append(Stream(page: location, client: client, connection: connection))
        if served(location) { model.page(for: location).showBanner() }
        watch(connection)
    }

    private func watch(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] _, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if done || error != nil {
                    connection.cancel()
                    self.streams.removeAll { $0.connection === connection }
                    self.model.closeUnused()
                    return
                }
                self.watch(connection)
            }
        }
    }

    private func message(_ request: Request, _ connection: NWConnection) {
        guard request.headers["content-type"]?.hasPrefix("application/json") == true,
              let location = request.query["page"], let client = request.query["client"], served(location),
              let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            return respond(connection, 400, "text/plain", Data("Bad message".utf8))
        }
        guard Self.messages.contains(body["type"] as? String ?? "") else {
            return respond(connection, 200, "application/json", Data("{\"value\":null}".utf8))
        }
        model.page(for: location).handle(body, frame: nil, client: client) { [weak self] value, error in
            let reply: [String: Any] = error.map { ["error": $0] } ?? ["value": value ?? NSNull()]
            let json = JSONSerialization.isValidJSONObject(reply) ? (try? JSONSerialization.data(withJSONObject: reply)) : nil
            self?.respond(connection, 200, "application/json", json ?? Data("{\"value\":null}".utf8))
        }
    }

    private func cross(_ request: Request, _ connection: NWConnection) {
        guard let body = Self.json(request), let location = body["page"] as? String, let crossed = body["crossed"] as? Bool, served(location) else {
            return respond(connection, 400, "text/plain", Data("Bad request".utf8))
        }
        model.cross([location], crossed)
        respond(connection, 200, "application/json", Data("{}".utf8))
    }

    private func markRead(_ request: Request, _ connection: NWConnection) {
        guard let body = Self.json(request), let location = body["page"] as? String, served(location) else {
            return respond(connection, 400, "text/plain", Data("Bad request".utf8))
        }
        model.markRead(location)
        respond(connection, 200, "application/json", Data("{}".utf8))
    }

    private func remove(_ request: Request, _ connection: NWConnection) {
        guard let location = Self.json(request)?["page"] as? String, served(location), let entry = model.listing.entry(location) else {
            return respond(connection, 400, "text/plain", Data("Bad request".utf8))
        }
        removed[location] = (entry, model.trash([location]))
        respond(connection, 200, "application/json", Data("{}".utf8))
    }

    private func restore(_ request: Request, _ connection: NWConnection) {
        guard let location = Self.json(request)?["page"] as? String, let gone = removed.removeValue(forKey: location) else {
            return respond(connection, 400, "text/plain", Data("Bad request".utf8))
        }
        model.restore([gone.entry], files: gone.files)
        respond(connection, 200, "application/json", Data("{}".utf8))
    }

    private static func json(_ request: Request) -> [String: Any]? {
        guard request.headers["content-type"]?.hasPrefix("application/json") == true else { return nil }
        return (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
    }

    private func page(_ location: String, _ request: Request, _ connection: NWConnection) {
        guard served(location) else { return file(location, request, connection) }
        let page = model.page(for: location)
        let folder = Self.folder(of: location)
        switch page.kind {
        case .url:
            respond(connection, 302, "text/plain", Data(), headers: ["Location": location])
        case .pdf:
            guard let data = FileManager.default.contents(atPath: location) else { return gone(connection) }
            respond(connection, 200, "application/pdf", data)
        case .jsx:
            Task {
                switch await Builder.build(location) {
                case .built(let index):
                    let html = (try? String(contentsOf: index, encoding: .utf8)) ?? ""
                    respond(connection, 200, "text/html; charset=utf-8", Data(document(html, page, folder: index.deletingLastPathComponent().path).utf8))
                case .failed(let failures):
                    respond(connection, 200, "text/html; charset=utf-8", Data(document(Builder.failurePage(location, failures), page, folder: folder).utf8))
                }
            }
        default:
            guard let data = FileManager.default.contents(atPath: location) else { return gone(connection) }
            respond(connection, 200, "text/html; charset=utf-8", Data(document(source(page, data), page, folder: folder).utf8))
        }
    }

    private func gone(_ connection: NWConnection) {
        respond(connection, 404, "text/html; charset=utf-8", Data("<!doctype html><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><p>This page's file is gone.</p><p><a href=\"/\">Pages</a></p>".utf8))
    }

    private func file(_ path: String, _ request: Request, _ connection: NWConnection) {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        let encoded = Self.url(path)
        guard sources.contains(where: { location, source in
                  served(location) && (source.folders.contains { path.hasPrefix($0 + "/") } || source.text.contains(path) || source.text.contains(encoded))
              }),
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
              let part = LocalFiles.read(path, range: request.headers["range"]) else {
            return respond(connection, 404, "text/plain", Data("Not found".utf8))
        }
        let type = UTType(filenameExtension: (path as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        respond(connection, part.range == nil ? 200 : 206, type, part.body, headers: part.headers)
    }

    // MARK: Documents

    private func source(_ page: Page, _ data: Data?) -> String {
        let raw = String(decoding: data ?? Data(), as: UTF8.self)
        let text = [.html, .md, .mail].contains(page.kind) ? Quote.inline(raw, in: URL(fileURLWithPath: Self.folder(of: page.location))) : raw
        return page.kind == .html ? text : page.wrapped(Data(text.utf8))
    }

    private func served(_ location: String) -> Bool {
        model.listing.entry(location).map { !model.isDraft($0) } ?? false
    }

    private func document(_ html: String, _ page: Page, folder: String) -> String {
        let html = LocalFiles(folder: folder).rewrite(html, url: Self.url)
            .replacingOccurrences(of: #"<meta\b[^>]*\bname\s*=\s*["']?viewport\b[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
        sources[page.location] = Source(folders: Array(Set([Self.folder(of: page.location), folder])), text: html)
        let head = self.head(for: page)
        if let open = html.range(of: #"<head\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: open.upperBound..<open.upperBound, with: head)
        }
        if let open = html.range(of: #"<html\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: open.upperBound..<open.upperBound, with: "<head>" + head + "</head>")
        }
        return "<!doctype html><head>" + head + "</head>" + html
    }

    private func head(for page: Page) -> String {
        var settings: [String: JSONValue] = ["local": .bool(true), "built": .bool(page.kind == .jsx), "freeze": .bool(false)]
        if page.kind == .mail { settings["mailFont"] = .string(Page.mailFont()) }
        func inline(_ value: JSONValue) -> String { JSON.string(value, pretty: false).replacingOccurrences(of: "<", with: "\\u003c") }
        let answers = inline(.object(page.sidecar.answers))
        let api = inline(.array(page.sidecar.questions.map { .string($0) }))
        let proposed = inline(.object(page.sidecar.proposed))
        return """
        <meta class="bridge-remote" name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, viewport-fit=cover">
        \(Self.app)
        <script class="bridge-remote">window.__bridgePhone = \(inline(.object(["banner": page.currentBanner.map(JSONValue.string) ?? .null, "version": .string(Self.version)])));</script>
        <script class="bridge-remote" src="/bridge/runtime.js?v=\(Self.version)"></script>
        <script class="bridge-remote">__bridgeInit(\(inline(.object(settings))));</script>
        <script class="bridge-remote">window.__bridgeAnswers = \(answers);
        window.__bridgeApi = \(api);
        window.__bridgeProposed = \(proposed);
        \(Page.pageAPI)</script>
        """
    }

    private func entries(crossed: Bool) -> [BridgeEntry] {
        model.listing.bridges.filter { $0.crossed == crossed && !model.isDraft($0) }.sorted { $0.presentedAt > $1.presentedAt }
    }

    private func listSignature() -> String {
        (entries(crossed: false).map { "\($0.location) \($0.title) \($0.unread) \(model.status(of: $0)) \(model.waits($0))" }
            + entries(crossed: true).map { "\($0.location) \($0.title)" }).joined(separator: "\n")
    }

    static let icons = [
        "waiting": #"<svg viewBox="0 0 24 24"><path d="M3 13h5l1.5 2.5h5L16 13h5"/><path d="M3 13v5a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-5l-2.6-7.2A2 2 0 0 0 16.5 4.5h-9a2 2 0 0 0-1.9 1.3Z"/><path d="M8.5 8h7M7.5 10.5h9"/></svg>"#,
        "all": #"<svg viewBox="0 0 24 24"><path d="M3 15h5l1.5 2.5h5L16 15h5"/><path d="M3 15v3.5a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V15l-2.2-5.5H5.2Z"/><path d="M5.5 6.5h13M7 3.5h10"/></svg>"#,
        "earlier": #"<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>"#,
        "folder": #"<svg viewBox="0 0 24 24"><path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/></svg>"#,
        "doc": #"<svg viewBox="0 0 24 24"><path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/></svg>"#,
    ]

    private func listData() -> JSONValue {
        let drafts = Paths.drafts.path
        let quiet = Set(model.quietProjects())
        let projects = (model.listing.projects.contains(drafts) ? [drafts] : []) + model.listing.projects.filter { $0 != drafts && !quiet.contains($0) }
        let scopes: [(id: String, scope: Scope, icon: String)] = [("waiting", .waiting, "waiting"), ("all", .all, "all"), ("earlier", .earlier, "earlier")]
            + projects.map { ("project:" + $0, .project($0), $0 == drafts ? "doc" : "folder") }
        let names = Dictionary(model.listing.projects.map { ($0, model.name(ofProject: $0)) }, uniquingKeysWith: { first, _ in first })
        let dates = ISO8601DateFormatter()
        let pages = model.listing.bridges.filter { !model.isDraft($0) }.map { entry -> JSONValue in
            let state = entry.crossed ? "crossed" : model.status(of: entry) == "sent" ? "sent" : entry.unread ? "unread" : "read"
            return .object([
                "page": .string(entry.location),
                "title": .string(entry.title),
                "state": .string(state),
                "agent": .number(Double(entry.session.isEmpty ? 0 : Model.colourIndex(of: entry.session) + 1)),
                "project": .string(names[entry.project] ?? model.name(ofProject: entry.project)),
                "presented": .string(dates.string(from: entry.presentedAt)),
            ])
        }
        return .object([
            "pages": .array(pages),
            "scopes": .array(scopes.map { item in
                .object([
                    "id": .string(item.id),
                    "name": .string(ScopeCell.name(of: item.scope, model: model)),
                    "icon": .string(item.icon),
                    "count": .number(Double(item.id.hasPrefix("project:") ? 0 : ScopeCell.count(of: item.scope, model: model))),
                    "pages": .array(model.bridges(in: item.scope).filter { !model.isDraft($0) }.map { .string($0.location) }),
                ])
            }),
        ])
    }

    private func listDocument() -> String {
        let drafts = Paths.drafts.path
        let quiet = Set(model.quietProjects())
        let names = Dictionary(model.listing.projects.map { ($0, model.name(ofProject: $0)) }, uniquingKeysWith: { first, _ in first })
        let statuses = Dictionary(model.listing.bridges.map { ($0.location, model.status(of: $0)) }, uniquingKeysWith: { first, _ in first })
        let projects = (model.listing.projects.contains(drafts) ? [drafts] : []) + model.listing.projects.filter { $0 != drafts && !quiet.contains($0) }
        let scopes: [(id: String, scope: Scope, icon: String)] = [("waiting", .waiting, "waiting"), ("all", .all, "all"), ("earlier", .earlier, "earlier")]
            + projects.map { ("project:" + $0, .project($0), $0 == drafts ? "doc" : "folder") }
        func row(_ entry: BridgeEntry, subtitle: Bool) -> String {
            let state = entry.crossed ? "crossed" : statuses[entry.location] == "sent" ? "sent" : entry.unread ? "unread" : "read"
            let title = entry.crossed ? "<s>\(Self.escape(entry.title))</s>" : Self.escape(entry.title)
            let spoken = ["unread", "sent"].contains(state) ? "<i class=\"bridge-phone-hidden\">, \(state)</i>" : ""
            let agent = entry.session.isEmpty ? 0 : Model.colourIndex(of: entry.session) + 1
            let project = subtitle ? "<span>\(Self.escape(names[entry.project] ?? model.name(ofProject: entry.project)))</span>" : ""
            let verb = entry.crossed ? "Uncross" : "Cross off"
            let action = "<div class=\"bridge-phone-swipe\"><button type=\"button\" class=\"bridge-phone-remove\" tabindex=\"-1\" aria-label=\"Remove \(Self.escape(entry.title))\"><b>Remove</b></button>"
                + "<button type=\"button\" class=\"bridge-phone-cross\" tabindex=\"-1\" aria-label=\"\(verb) \(Self.escape(entry.title))\"><b>\(verb)</b></button></div>"
            return "<li data-state=\"\(state)\" data-page=\"\(Self.escape(entry.location))\"><a href=\"\(Self.escape(Self.url("/p" + entry.location)))\"><b>\(title)</b>\(spoken)<em data-agent=\"\(agent)\"></em><time>\(SidebarController.ago(entry.presentedAt))</time>\(project)</a>\(action)</li>"
        }
        func link(_ item: (id: String, scope: Scope, icon: String)) -> String {
            let count = ScopeCell.count(of: item.scope, model: model)
            return "<a href=\"#\(Self.escape(item.id.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? item.id))\">\(Self.icons[item.icon]!)<b>\(Self.escape(ScopeCell.name(of: item.scope, model: model)))</b><small>\(count > 0 && !item.id.hasPrefix("project:") ? String(count) : "")</small></a>"
        }
        let sidebar = scopes.prefix(3).map(link).joined() + "<hr>" + scopes.dropFirst(3).map(link).joined()
        let lists = scopes.map { item in
            let shown = model.bridges(in: item.scope).filter { !model.isDraft($0) }
            let rows = shown.isEmpty ? "<li class=\"bridge-phone-empty\">Nothing here.</li>" : shown.map { row($0, subtitle: !item.id.hasPrefix("project:")) }.joined(separator: "\n")
            return """
            <section class="bridge-phone-list" data-screen="\(Self.escape(item.id))" hidden>
            <h1>\(Self.escape(ScopeCell.name(of: item.scope, model: model)))</h1>
            <ul class="bridge-phone-rows">\(rows)</ul>
            </section>
            """
        }.joined(separator: "\n")
        return Self.listTemplate
            .replacingOccurrences(of: "<!-- head -->", with: Self.app)
            .replacingOccurrences(of: "<!-- sidebar -->", with: sidebar)
            .replacingOccurrences(of: "<!-- lists -->", with: lists)
    }

    nonisolated static func url(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
    }

    static func folder(of location: String) -> String {
        URL(fileURLWithPath: location).deletingLastPathComponent().path
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    struct Request {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data

        init?(_ data: Data) {
            guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
            let lines = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let length = Int(headers["content-length"] ?? "") ?? 0
            guard length >= 0, data.distance(from: end.upperBound, to: data.endIndex) >= length else { return nil }
            let parts = lines[0].split(separator: " ")
            let target = parts.count >= 2 ? String(parts[1]) : ""
            let components = URLComponents(string: "http://localhost" + target)
            self.method = parts.first.map(String.init) ?? ""
            self.path = components?.percentEncodedPath.removingPercentEncoding ?? ""
            self.query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            self.headers = headers
            self.body = data[end.upperBound..<data.index(end.upperBound, offsetBy: length)]
        }
    }
}
