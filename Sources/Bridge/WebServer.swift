import Foundation
import Network
import zlib
import UniformTypeIdentifiers
import BridgeCore

final class WebServer {
    static let messages: Set<String> = ["ready", "shape", "record", "propose", "send", "pin", "note", "size", "error", "cursor", "act", "changes", "seen"]

    static let visitorMessages: Set<String> = ["ready", "shape", "record", "send", "pin", "note", "cursor", "act", "changes", "seen"]

    static let web = Bundle.module.url(forResource: "web", withExtension: nil)!

    static let script = Data((try! String(contentsOf: web.appendingPathComponent("remote.js"), encoding: .utf8) + "\n" + Page.runtime).utf8)

    static let shell: [String: (file: String, type: String)] = [
        "/bridge/phone.css": ("phone.css", "text/css; charset=utf-8"),
    ]

    static let version = String(UUID().uuidString.prefix(8))

    static func caching(_ request: Request) -> [String: String] {
        request.query["v"] == version ? ["Cache-Control": "public, max-age=31536000, immutable"] : [:]
    }

    struct Stream {
        let page: String
        let client: String
        let device: String?
        let visitor: Visitor?
        let connection: NWConnection
        var visible = true
    }

    struct Source {
        let folders: [String]
        var text: String
        var shown: Set<String>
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
    var watched: Bool { streams.contains { !$0.page.isEmpty && $0.visible } }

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
            if let owner = await Tailnet.owner() { Settings.owner = owner }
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
        send(code, arguments, to: streams.filter { $0.page == location && $0.client != client })
    }

    private func send(_ code: String, _ arguments: [String: Any], to targets: [Stream]) {
        let message: [String: Any] = ["code": code, "args": arguments]
        guard !targets.isEmpty, JSONSerialization.isValidJSONObject(message), let json = try? JSONSerialization.data(withJSONObject: message) else { return }
        let event = Data("data: ".utf8) + json + Data("\n\n".utf8)
        for stream in targets { stream.connection.send(content: event, completion: .contentProcessed { _ in }) }
    }

    func apply(_ page: Page, except client: String?) {
        for stream in streams where stream.page == page.location && stream.client != client {
            send("__bridge.apply(payload)", ["payload": page.readyPayload(viewing: nil, visitor: stream.visitor)], to: [stream])
        }
    }

    func seen(_ prints: [String], on location: String, by visitor: Visitor?, except client: String?) {
        send("__bridge.seen(prints)", ["prints": prints], to: streams.filter { $0.page == location && $0.client != client && $0.visitor?.login == visitor?.login })
    }

    func text(of location: String) -> String? { sources[location]?.text }

    func shows(_ location: String) -> Bool {
        streams.contains { $0.page == location && $0.visitor == nil && $0.visible }
    }

    func meet(on location: String) {
        guard let page = model.pages[location], page.person == nil else { return }
        let here = streams.filter { $0.page == location }
        let onMac = page.webView.window != nil
        if page.ready { page.call("__bridge.meet(together, here)", ["together": !here.isEmpty, "here": present(on: page, for: nil).map(\.json)]) }
        for stream in here {
            send("__bridge.meet(together, here)", ["together": onMac || Set(here.map { $0.device ?? $0.client }).count > 1,
                                                   "here": present(on: page, for: stream.visitor).map(\.json)], to: [stream])
        }
    }

    struct Present: Equatable {
        let name: String
        let colour: Int
        let devices: [String]

        var json: [String: Any] { ["name": name, "colour": colour, "devices": devices] }
    }

    func present(on page: Page, for viewer: Visitor?) -> [Present] {
        let here = Dictionary(grouping: streams.filter { $0.page == page.location && $0.visitor?.login != viewer?.login }) { $0.visitor?.login }
            .mapValues { Array(Set($0.map { $0.device ?? $0.client })).sorted() }
        var present = page.sidecar.people.compactMap { login, person in here[login].map { Present(name: person.name, colour: person.colour, devices: $0) } }.sorted { $0.colour < $1.colour }
        let owner = (page.webView.window != nil ? [""] : []) + (here[nil] ?? [])
        if viewer != nil, !owner.isEmpty { present.insert(Present(name: Settings.ownerName, colour: 0, devices: owner), at: 0) }
        return present
    }

    func device(of client: String?) -> String? {
        streams.last { $0.client == client }?.device ?? client
    }

    func act(_ acts: [Page.Act], on location: String, except client: String?) {
        for stream in streams where stream.page == location && stream.client != client {
            send("__bridge.replay(acts)", ["acts": acts.map { $0.seen(by: stream.visitor?.login) }], to: [stream])
        }
    }

    enum Audience { case everyone, owner, visitors }

    func cursor(_ cursor: [String: Any], on location: String, except client: String?, for audience: Audience = .everyone) {
        let device = device(of: client)
        send("__bridge.point(cursor)", ["cursor": cursor], to: streams.filter { $0.page == location && $0.client != client && (device == nil || $0.device != device) && (audience == .everyone || ($0.visitor == nil) == (audience == .owner)) })
    }

    func rewritten(_ page: Page, from previous: Data?) {
        guard streams.contains(where: { $0.page == page.location }) else { return }
        let local = LocalFiles(folder: Self.folder(of: page.location))
        let html = local.rewrite(source(page, page.lastContent), url: Self.url)
        sources[page.location]?.text = html
        sources[page.location]?.shown = ShownFiles.paths(in: html, folder: Self.folder(of: page.location), kind: page.kind)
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
        let visitor: Visitor?
        switch Visitor.caller(request.headers, owner: Settings.owner) {
        case .owner: visitor = nil
        case .visitor(let found): visitor = found
        case .unknown: return respond(connection, 403, "text/plain", Data("Tailscale did not say who is asking".utf8))
        }
        if visitor != nil, ["/cross", "/read", "/remove", "/restore"].contains(request.path) {
            return respond(connection, 403, "text/plain", Data("Only this Mac's owner may do that".utf8))
        }
        switch (request.method, request.path) {
        case ("GET", "/list.json"):
            let list = Data(JSON.string(visitor.map(sharedData) ?? listData(), pretty: false).utf8)
            if request.headers["accept-encoding"]?.contains("gzip") == true {
                respond(connection, 200, "application/json", Self.gzip(list), headers: ["Content-Encoding": "gzip"])
            } else {
                respond(connection, 200, "application/json", list)
            }
        case ("GET", "/bridge/runtime.js"):
            respond(connection, 200, "text/javascript; charset=utf-8", Self.script, headers: Self.caching(request))
        case ("GET", let path) where Self.shell[path] != nil:
            let (name, type) = Self.shell[path]!
            respond(connection, 200, type, (try? Data(contentsOf: Self.web.appendingPathComponent(name))) ?? Data(), headers: Self.caching(request))
        case ("GET", "/bridge/pele.js"):
            respond(connection, 200, "text/javascript; charset=utf-8", Data(Page.pele.utf8), headers: Self.caching(request))
        case ("GET", "/events"):
            open(request, connection, visitor)
        case ("POST", "/message"):
            message(request, connection, visitor)
        case ("POST", "/cross"):
            cross(request, connection)
        case ("POST", "/read"):
            markRead(request, connection)
        case ("POST", "/remove"):
            remove(request, connection)
        case ("POST", "/restore"):
            restore(request, connection)
        case ("GET", let path) where path.hasPrefix("/p/"):
            page(String(path.dropFirst(2)), request, connection, visitor)
        case ("GET", let path):
            file(path, request, connection, visitor)
        default:
            respond(connection, 400, "text/plain", Data("Bad request".utf8))
        }
    }

    private func respond(_ connection: NWConnection, _ status: Int, _ type: String, _ body: Data, headers: [String: String] = [:]) {
        let reasons = [200: "OK", 206: "Partial Content", 302: "Found", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 421: "Misdirected Request"]
        var head = "HTTP/1.1 \(status) \(reasons[status] ?? "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in headers.merging(["Cache-Control": "no-store"], uniquingKeysWith: { mine, _ in mine }) { head += "\(name): \(value)\r\n" }
        connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    static func gzip(_ data: Data) -> Data {
        var stream = z_stream()
        deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        defer { deflateEnd(&stream) }
        var input = data
        var output = Data(count: Int(deflateBound(&stream, UInt(data.count))))
        let capacity = output.count
        input.withUnsafeMutableBytes { (inputBytes: UnsafeMutableRawBufferPointer) in
            output.withUnsafeMutableBytes { (outputBytes: UnsafeMutableRawBufferPointer) in
                stream.next_in = inputBytes.bindMemory(to: Bytef.self).baseAddress
                stream.avail_in = uInt(data.count)
                stream.next_out = outputBytes.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(capacity)
                deflate(&stream, Z_FINISH)
            }
        }
        return output.prefix(Int(stream.total_out))
    }

    // MARK: Routes

    private func open(_ request: Request, _ connection: NWConnection, _ visitor: Visitor?) {
        guard let client = request.query["client"] else { return respond(connection, 400, "text/plain", Data("No client".utf8)) }
        let location = request.query["page"] ?? ""
        guard location.isEmpty || served(location, to: visitor) else { return respond(connection, 400, "text/plain", Data("Not served".utf8)) }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\n: \n\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        let device = request.query["device"]
        streams.append(Stream(page: location, client: client, device: device, visitor: visitor, connection: connection))
        meet(on: location)
        if served(location) { model.page(for: location).showBanner() }
        model.onChange()
        watch(connection)
    }

    private func watch(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] _, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if done || error != nil {
                    connection.cancel()
                    let gone = self.streams.filter { $0.connection === connection }
                    self.streams.removeAll { $0.connection === connection }
                    for stream in gone { self.left(stream) }
                    self.model.closeUnused()
                    return
                }
                self.watch(connection)
            }
        }
    }

    private func left(_ stream: Stream) {
        guard let page = model.pages[stream.page] else { return }
        let device = stream.device ?? stream.client
        if !streams.contains(where: { $0.page == stream.page && ($0.device ?? $0.client) == device }) { page.point(["id": device, "gone": true], except: stream.client) }
        meet(on: stream.page)
        model.onChange()
    }

    private func message(_ request: Request, _ connection: NWConnection, _ visitor: Visitor?) {
        guard request.headers["content-type"]?.hasPrefix("application/json") == true,
              let location = request.query["page"], let client = request.query["client"], served(location, to: visitor),
              var body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            return respond(connection, 400, "text/plain", Data("Bad message".utf8))
        }
        if body["type"] as? String == "visible" {
            for index in streams.indices where streams[index].client == client && streams[index].visitor?.login == visitor?.login { streams[index].visible = body["visible"] as? Bool ?? true }
            return respond(connection, 200, "application/json", Data("{\"value\":null}".utf8))
        }
        if visitor != nil { body["shape"] = nil }
        guard (visitor == nil ? Self.messages : Self.visitorMessages).contains(body["type"] as? String ?? "") else {
            return respond(connection, 200, "application/json", Data("{\"value\":null}".utf8))
        }
        model.page(for: location).handle(body, frame: nil, client: client, visitor: visitor) { [weak self] value, error in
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

    private func page(_ location: String, _ request: Request, _ connection: NWConnection, _ visitor: Visitor?) {
        guard served(location, to: visitor) else { return file(location, request, connection, visitor) }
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
                    respond(connection, 200, "text/html; charset=utf-8", Data(document(html, page, folder: index.deletingLastPathComponent().path, visitor).utf8))
                case .failed(let failures):
                    respond(connection, 200, "text/html; charset=utf-8", Data(document(Builder.failurePage(location, failures), page, folder: folder, visitor).utf8))
                }
            }
        default:
            guard let data = FileManager.default.contents(atPath: location) else { return gone(connection) }
            respond(connection, 200, "text/html; charset=utf-8", Data(document(source(page, data), page, folder: folder, visitor).utf8))
        }
    }

    private func gone(_ connection: NWConnection) {
        respond(connection, 404, "text/html; charset=utf-8", Data("<!doctype html><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><p>This page's file is gone.</p><p><a href=\"/\">Pages</a></p>".utf8))
    }

    private func file(_ path: String, _ request: Request, _ connection: NWConnection, _ visitor: Visitor?) {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        let encoded = Self.url(path)
        guard sources.contains(where: { location, source in
                  guard served(location, to: visitor) else { return false }
                  if visitor != nil {
                      let build = Paths.builds.appendingPathComponent(Paths.id(for: location)).path
                      guard Kind.of(location) == .jsx else { return source.shown.contains(path) }
                      return path.hasPrefix(build + "/") || ShownFiles.quotes(path, encoded: encoded, in: source.text)
                  }
                  return (source.folders.contains { path.hasPrefix($0 + "/") } || source.text.contains(path) || source.text.contains(encoded))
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

    private func served(_ location: String, to visitor: Visitor? = nil) -> Bool {
        model.listing.entry(location).map { !model.isDraft($0) && $0.person == nil && (visitor == nil || $0.shared == true) } ?? false
    }

    func link(to location: String) -> String? {
        if case .serving(let address) = tailnet { return address + "/p" + Self.url(location) }
        return Env.test ? "http://localhost:\(port ?? 0)/p" + Self.url(location) : nil
    }

    func dropVisitors(from location: String) {
        let gone = streams.filter { $0.page == location && $0.visitor != nil }
        for stream in gone { stream.connection.cancel() }
        streams.removeAll { $0.page == location && $0.visitor != nil }
        for stream in gone { left(stream) }
    }

    private func document(_ html: String, _ page: Page, folder: String, _ visitor: Visitor?) -> String {
        let html = LocalFiles(folder: folder).rewrite(html, url: Self.url)
            .replacingOccurrences(of: #"<meta\b[^>]*\bname\s*=\s*["']?viewport\b[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
        sources[page.location] = Source(folders: Array(Set([Self.folder(of: page.location), folder])), text: html, shown: ShownFiles.paths(in: html, folder: folder, kind: page.kind))
        let head = self.head(for: page, visitor)
        if let open = html.range(of: #"<head\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: open.upperBound..<open.upperBound, with: head)
        }
        if let open = html.range(of: #"<html\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: open.upperBound..<open.upperBound, with: "<head>" + head + "</head>")
        }
        return "<!doctype html><head>" + head + "</head>" + html
    }

    private func head(for page: Page, _ visitor: Visitor?) -> String {
        var settings: [String: JSONValue] = ["local": .bool(true), "built": .bool(page.kind == .jsx), "freeze": .bool(false), "visitor": .bool(visitor != nil)]
        if page.kind == .mail { settings["mailFont"] = .string(Page.mailFont()) }
        func inline(_ value: JSONValue) -> String { JSON.string(value, pretty: false).replacingOccurrences(of: "<", with: "\\u003c") }
        let answers = inline(.object(page.answers(of: visitor)))
        let api = inline(.array(page.sidecar.questions.map { .string($0) }))
        let proposed = inline(.object(page.sidecar.proposed))
        return """
        <meta class="bridge-remote" name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, viewport-fit=cover">
        <link class="bridge-remote" rel="stylesheet" href="/bridge/phone.css?v=\(Self.version)">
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
        model.listing.bridges.filter { $0.crossed == crossed && !model.isDraft($0) && $0.person == nil }.sorted { $0.presentedAt > $1.presentedAt }
    }

    private func listSignature() -> String {
        (entries(crossed: false).map { entry in
            let status = model.status(of: entry)
            let sent = model.pages[entry.location]?.sidecar.people.filter { $0.value.sentAt != nil }.keys.sorted() ?? []
            return "\(entry.shared == true) \(entry.presentedAt) \(sent) \(entry.location) \(entry.title) \(entry.unread) \(status) \(status == "open" && model.attended(entry))"
        }
            + entries(crossed: true).map { "\($0.location) \($0.title)" }).joined(separator: "\n")
    }

    private func sharedData(for visitor: Visitor) -> JSONValue {
        let dates = ISO8601DateFormatter()
        return .object(["owner": .string(Settings.ownerName), "pages": .array(model.newestFirst().filter { served($0.location, to: visitor) && !$0.crossed }.map { entry in
            let sidecar = model.pages[entry.location]?.sidecar ?? Sidecar.peek(Paths.sidecar(for: entry.location))
            return .object(["sent": .bool(sidecar.people[visitor.login]?.sentAt != nil), "page": .string(entry.location), "title": .string(entry.title), "presented": .string(dates.string(from: entry.presentedAt))])
        })])
    }

    private func listData() -> JSONValue {
        let drafts = Paths.drafts.path
        let quiet = Set(model.quietProjects())
        let projects = (model.listing.projects.contains(drafts) ? [drafts] : []) + model.sortedProjects().filter { $0 != drafts && !$0.hasPrefix(Model.personPrefix) && !quiet.contains($0) }
        let scopes: [(id: String, scope: Scope, icon: String)] = [("waiting", .waiting, "waiting"), ("all", .all, "all"), ("earlier", .earlier, "earlier")]
            + projects.map { ("project:" + $0, .project($0), $0 == drafts ? "doc" : "folder") }
        let names = model.projectNames()
        let dates = ISO8601DateFormatter()
        let pages = model.listing.bridges.filter { !model.isDraft($0) && $0.person == nil }.map { entry -> JSONValue in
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
                    "count": .number(Double(item.id.hasPrefix("project:") ? 0 : model.bridges(in: item.scope).filter { !$0.crossed && $0.person == nil }.count)),
                    "pages": .array(model.bridges(in: item.scope).filter { !model.isDraft($0) && $0.person == nil }.map { .string($0.location) }),
                ])
            }),
        ])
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
