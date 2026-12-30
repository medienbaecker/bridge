import AppKit
import WebKit
import CryptoKit
import BridgeCore

final class Page: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    static let world = WKContentWorld.world(name: "bridge")
    static let runtime: String = {
        let web = Bundle.module.url(forResource: "web", withExtension: nil)!
        func read(_ name: String) -> String { (try? String(contentsOf: web.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        let css = ["page": read("page.css"), "ui": ".bridge-visitor {\n" + read("face.css") + "}\n:root {\n" + read("following.css") + "}\n" + read("ui.css")]
        return "const __BRIDGE_CSS = \(JSON.string(css, pretty: false));\nconst __BRIDGE_COLOURS = \(JSON.string(JSONValue.array(Face.colours.map { .string(String(format: "#%06x", $0)) }), pretty: false));\n" + read("idiomorph.js") + "\n" + read("marked.js") + "\n" + read("prism.js") + "\n" + read("diff.js") + "\n" + read("coop.js") + "\n" + read("bridge.js")
    }()
    static let pageAPI: String = {
        let web = Bundle.module.url(forResource: "web", withExtension: nil)!
        return (try? String(contentsOf: web.appendingPathComponent("page-api.js"), encoding: .utf8)) ?? ""
    }()
    static let pele: String = {
        let web = Bundle.module.url(forResource: "web", withExtension: nil)!
        return (try? String(contentsOf: web.appendingPathComponent("pele.js"), encoding: .utf8)) ?? ""
    }()
    static let frameScroll: String = {
        let web = Bundle.module.url(forResource: "web", withExtension: nil)!
        return (try? String(contentsOf: web.appendingPathComponent("frame-scroll.js"), encoding: .utf8)) ?? ""
    }()

    let location: String
    let kind: Kind
    let preview: Bool
    let freezing: Bool
    unowned let model: Model
    let webView: PageWebView
    let files: LocalFiles?
    let sidecarURL: URL
    var sidecar: Sidecar
    var title: String
    var viewingVersion: Int?
    var ready = false
    /// The file behind a listed bridge is gone, e.g. a crossed one whose session deleted its folder.
    var missing = false
    var unknownClasses: [String] = []
    var collidingClasses: [String] = []
    var note: String?
    var undelivered: String?
    var lastContent: Data?
    var versionContent: Data?
    var lastWritten: Data?
    var unreadable: (any Error)?
    var lastData: Data?
    var watcher: Watcher?
    var media: [String: Date] = [:]
    var buildFailed = false
    var buildFailures: [String] = []
    var frames: [WKFrameInfo] = []
    var frameLinks: [String: Links] = [:]
    var shape: String?
    var offers: [(value: String, label: String)] = []
    var shapedContent: Data?
    var bump: (content: Data?, why: String)?
    var zoom: CGFloat = 1 { didSet { webView.pageZoom = zoom } }
    var drives: [String: [String: Any]] = [:]
    var errors: [String] = []
    var pinning = false
    var remote: Remote?

    struct Remote: Equatable {
        let pinning: Bool
        let sent: Bool
        let readOnly: Bool
        let here: [WebServer.Present]

        init(_ body: [String: Any]) {
            pinning = body["pinning"] as? Bool == true
            sent = body["sent"] as? Bool == true
            readOnly = body["readOnly"] as? Bool == true
            here = (body["here"] as? [[String: Any]] ?? []).compactMap { person in
                guard let name = person["name"] as? String, let colour = person["index"] as? Int, colour >= 0, let devices = person["devices"] as? [String] else { return nil }
                return WebServer.Present(name: name, colour: colour, devices: devices)
            }
        }
    }

    init(location: String, model: Model, preview: Bool = false, freezing: Bool = false) {
        self.location = location
        self.preview = preview
        self.freezing = freezing
        self.kind = Kind.of(location)
        self.model = model
        self.sidecarURL = Paths.sidecar(for: location)
        do { self.sidecar = try Sidecar.load(sidecarURL) } catch { self.sidecar = Sidecar(); self.unreadable = error }
        self.title = model.listing.entry(location)?.title ?? BridgeEntry.defaultTitle(location)
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        // For pages without a charset.
        config.preferences.setValue("utf-8", forKey: "defaultTextEncodingName")
        files = kind == .html ? LocalFiles(folder: URL(fileURLWithPath: location).deletingLastPathComponent().path) : nil
        if let files {
            config.setURLSchemeHandler(files, forURLScheme: LocalFiles.scheme)
            LocalFiles.register(in: config)
        }
        webView = PageWebView(frame: .zero, configuration: config)
        webView.isInspectable = true
        webView.allowsMagnification = true
        super.init()
        installScripts()
        config.userContentController.addScriptMessageHandler(self, contentWorld: Page.world, name: "bridge")
        if person != nil { config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "toolbar") }
        if Paths.inDrafts(location), !preview {
            for path in Self.attached(sidecar) { files?.allow(path) }
            webView.onFiles = { [weak self] urls in self?.attach(urls) }
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        if !preview {
            webView.onWindow = { [weak self] in self?.lookingChanged() }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(windowKeyChanged), name: name, object: nil)
            }
        }
        if kind != .url, !preview { watch() }
        if !preview, let shown = model.lastShown[location] {
            versionContent = shown.content
            shape = shown.shape
            zoom = shown.zoom
        }
    }

    struct Shown {
        let content: Data?
        let shape: String?
        let zoom: CGFloat
    }

    var shown: Shown { Shown(content: versionContent, shape: shape, zoom: zoom) }

    func watch() {
        let inPlace = media.keys.filter { Self.existingFolder(of: $0) == ($0 as NSString).deletingLastPathComponent }
        let files = [location, sidecarURL.path, Paths.dataFile(for: location).path] + inPlace.sorted()
        let folders = Set(media.keys.map(Self.existingFolder)).subtracting(inPlace.map { ($0 as NSString).deletingLastPathComponent }).sorted()
        guard files != watcher?.files || folders != watcher?.folders else { return }
        watcher = Watcher(files: files, folders: folders) { [weak self] in self?.fileChanged() }
    }

    static func existingFolder(of path: String) -> String {
        var folder = (path as NSString).deletingLastPathComponent
        while folder != "/", !FileManager.default.fileExists(atPath: folder) {
            folder = (folder as NSString).deletingLastPathComponent
        }
        return folder
    }

    static func stamp(_ path: String) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
    }

    func refreshMedia() {
        var changed: [String: String] = [:]
        for (path, was) in media {
            let now = Self.stamp(path)
            guard now != was else { continue }
            media[path] = now
            changed[path] = String(Int(now.timeIntervalSince1970 * 1000))
        }
        watch()
        guard !changed.isEmpty else { return }
        call("__bridge.refreshMedia(changed)", ["changed": changed])
        model.webServer?.tell(location, "__bridge.refreshMedia(changed)", ["changed": changed])
    }

    func installScripts() {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        guard person == nil else { return }
        var settings: [String: JSONValue] = ["local": .bool(kind != .url), "built": .bool(kind == .jsx), "freeze": .bool(freezing)]
        if kind == .mail { settings["mailFont"] = .string(Page.mailFont()) }
        let options = JSON.string(settings, pretty: false)
        controller.addUserScript(WKUserScript(source: Page.runtime + "\n__bridgeInit(\(options));", injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Page.world))
        if kind != .url {
            let answers = JSON.string(JSONValue.object(sidecar.answers), pretty: false)
            let api = JSON.string(JSONValue.array(sidecar.questions.map { .string($0) }), pretty: false)
            let proposed = JSON.string(JSONValue.object(sidecar.proposed), pretty: false)
            if site != nil { controller.addUserScript(WKUserScript(source: Page.frameScroll, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)) }
            controller.addUserScript(WKUserScript(source: "window.__bridgeAnswers = \(answers);\nwindow.__bridgeApi = \(api);\nwindow.__bridgeProposed = \(proposed);\n" + Page.pageAPI, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
    }

    func close() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "bridge", contentWorld: Page.world)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "toolbar", contentWorld: .page)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        watcher = nil
    }

    var bannerText: String? {
        if let v = viewingVersion, unreadable == nil, !missing {
            let when = sidecar.history.first { $0.n == v }.map { Self.clock.string(from: $0.at) } ?? ""
            return "Version \(v) of \(sidecar.version), as it was at \(when). Read-only; ⌘] goes forward."
        }
        return currentBanner
    }

    var currentBanner: String? {
        if let unreadable { return "Nothing here will be saved: \(unreadable)" }
        if missing { return "This page's file is gone: \(location). What was answered is kept." }
        if let undelivered { return undelivered }
        if let note { return note }
        // No echo of the answer here: the toolbar already shows the sent state, and an
        // answer can be far too long for chrome.
        return nil
    }

    static let clock: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f
    }()

    // MARK: Loading

    func load() {
        viewingVersion = nil
        if !acts.isEmpty {
            acts = []
            model.webServer?.reload(location)
        }
        crashedOut = false
        ready = false
        frames = []
        frameLinks = [:]
        drives = [:]
        errors = []
        // The page reads the record through a document-start script, which is a
        // snapshot taken at injection: re-inject on every load, or a reload sees stale answers.
        installScripts()
        if kind != .url {
            missing = !FileManager.default.fileExists(atPath: location)
            if missing {
                loadDocument("<!doctype html><html><head><title>\(title)</title></head><body><p class=\"muted\">This page's file is gone. What was answered is kept in the record.</p></body></html>")
                return
            }
        }
        switch kind {
        case .url:
            if let person, model.neighbours?.isAwake(location) != true {
                webView.loadHTMLString("<!doctype html><html><head><title>\(WebServer.escape(title))</title><style>:root { color-scheme: light dark; font: 13px -apple-system; } body { display: grid; place-content: center; height: 90vh; margin: 0; color: GrayText; }</style></head><body><p>\(WebServer.escape(person))’s Mac is asleep. The page opens again when it wakes.</p></body></html>", baseURL: nil)
                return
            }
            if let url = URL(string: location) { webView.load(URLRequest(url: url)) }
        case .html:
            lastContent = try? Data(contentsOf: URL(fileURLWithPath: location))
            if versionContent == nil { versionContent = lastContent }
            loadDocument(String(decoding: lastContent ?? Data(), as: UTF8.self))
        case .md, .mail, .diff, .text, .svg, .image:
            lastContent = try? Data(contentsOf: URL(fileURLWithPath: location))
            if versionContent == nil { versionContent = lastContent }
            loadDocument(wrapped(lastContent))
        case .pdf:
            webView.loadFileURL(URL(fileURLWithPath: location), allowingReadAccessTo: URL(fileURLWithPath: "/"))
        case .jsx:
            lastContent = try? Data(contentsOf: URL(fileURLWithPath: location))
            lastData = try? Data(contentsOf: Paths.dataFile(for: location))
            Task { @MainActor in
                switch await Builder.build(location) {
                case .built(let index):
                    buildFailed = false
                    buildFailures = []
                    note = nil
                    webView.loadFileURL(index, allowingReadAccessTo: URL(fileURLWithPath: "/"))
                case .failed(let failures):
                    buildFailed = true
                    buildFailures = failures.map { f in f.text + (f.line.map { " (\((f.file as NSString?)?.lastPathComponent ?? ""):\($0))" } ?? "") }
                    note = "Build failed: " + (failures.first?.text ?? "")
                    webView.loadHTMLString(Builder.failurePage(location, failures), baseURL: URL(fileURLWithPath: location))
                }
                model.onChange()
            }
        }
    }

    func presented(_ p: Presentation) {
        sidecar.present(p, page: location)
        save()
        if viewingVersion != nil { load() } else { fileChanged() }
    }

    func collected(by session: String) {
        guard sidecar.answered, sidecar.changedSinceCollected else { return }
        sidecar.collect(by: session)
        save()
    }

    func closed() {
        guard person == nil, sidecar.status == "open", viewingVersion == nil else { return }
        sidecar.status = "closed"
        sidecar.closedAt = Date()
        save()
    }

    func fileChanged() {
        guard kind != .url else { return }
        refreshMedia()
        if let data = try? Data(contentsOf: sidecarURL), data != lastWritten, data != sidecar.data() {
            lastWritten = data
            do { sidecar = try Sidecar.load(sidecarURL); unreadable = nil } catch { unreadable = error }
            model.onChange()
        }
        if FileManager.default.fileExists(atPath: location) == missing {
            load()
            model.onChange()
            return
        }
        if kind == .jsx {
            if let data = try? Data(contentsOf: Paths.dataFile(for: location)), data != lastData {
                lastData = data
                if !buildFailed {
                    call("__bridge.setData(json)", ["json": String(decoding: data, as: UTF8.self)])
                    model.webServer?.tell(location, "__bridge.setData(json)", ["json": String(decoding: data, as: UTF8.self)])
                }
            }
            if let data = try? Data(contentsOf: URL(fileURLWithPath: location)), data != lastContent {
                lastContent = data
                load()
                model.webServer?.reload(location)
            }
            return
        }
        if kind == .pdf { load(); model.webServer?.reload(location); return }
        guard kind.isDocument, kind != .jsx, let data = try? Data(contentsOf: URL(fileURLWithPath: location)), data != lastContent else { return }
        let previous = lastContent
        lastContent = data
        model.webServer?.rewritten(self, from: previous)
        if crashedOut { load(); model.onChange(); return }
        guard viewingVersion == nil else { return }
        var html = kind == .html ? String(decoding: data, as: UTF8.self) : wrapped(data)
        var before = kind == .html ? String(decoding: previous ?? Data(), as: UTF8.self) : wrapped(previous)
        if site != nil, let files { html = files.rewrite(html); before = files.rewrite(before) }
        Task { @MainActor in
            let result = try? await run("return __bridge.patch(html, previous)", ["html": html, "previous": before], in: Page.world)
            guard let result else {
                if !crashedOut { note = nil; load(); model.onChange() }
                return
            }
            note = nil
            if result["reload"]?.boolValue == true { load() } else { versionContent = lastContent }
            model.onChange()
        }
    }

    // MARK: Messages from the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any] else { replyHandler(nil, "bad message"); return }
        if message.name == "toolbar" {
            if message.frameInfo.isMainFrame { follow(Remote(body)) }
            replyHandler(nil, nil)
            return
        }
        handle(body, frame: message.frameInfo, replyHandler: replyHandler)
    }

    func follow(_ remote: Remote) {
        guard remote != self.remote else { return }
        self.remote = remote
        pinning = remote.pinning
        model.onChange()
    }

    var origin: String?
    var acts: [Act] = []
    var actNumber = 0

    var shownVersion: Int? { origin == nil ? viewingVersion : nil }

    func handle(_ body: [String: Any], frame: WKFrameInfo?, client: String? = nil, visitor: Visitor? = nil, replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let type = body["type"] as? String else { replyHandler(nil, "bad message"); return }
        origin = client
        defer { origin = nil }
        if type == "act" {
            repeated(body["acts"] as? [[String: Any]] ?? [], by: visitor?.login, from: client)
            replyHandler(nil, nil)
            return
        }
        if let visitor, answered(by: visitor, type, body, replyHandler) { return }
        switch type {
        case "ready":
            if client == nil {
                ready = true
                pinning = false
                let classes = body["classes"] as? [String: Any]
                unknownClasses = (classes?["unknown"] as? [String]) ?? []
                collidingClasses = (classes?["both"] as? [String]) ?? []
                if let t = body["title"] as? String, !t.isEmpty, viewingVersion == nil, !buildFailed, !preview { title = t; model.setTitle(t, for: location) }
                checkFrames()
            }
            fallthrough
        case "shape":
            if !preview, viewingVersion == nil, !buildFailed, !missing, !crashedOut, let shape = body["shape"] as? String {
                applyShape(shape, questions: body["questions"] as? [String] ?? [], api: body["api"] as? [String] ?? [])
                offers = (body["offers"] as? [[String]] ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
            }
            var payload = readyPayload(viewing: shownVersion, visitor: visitor)
            if type == "ready" {
                payload["acts"] = acts.map { $0.seen(by: visitor?.login) }
                payload["source"] = source(for: client) ?? NSNull()
            }
            replyHandler(payload, nil)
            model.webServer?.meet(on: location)
        case "frame-ready":
            if let frame, !frame.isMainFrame {
                frames.removeAll { $0.request.url == frame.request.url }
                frames.append(frame)
                for d in drives.values { call("__bridge.drive(prop, value, target)", d, in: frame) }
            }
            replyHandler(nil, nil)
        case "frame-links":
            if let frame, !frame.isMainFrame, let url = Self.document(frame.request.url) {
                frameLinks[url] = Links(rawValue: body["links"] as? String ?? "") ?? .external
            }
            replyHandler(nil, nil)
        case "drive":
            if let prop = body["prop"] as? String, let value = body["value"] as? String {
                let d: [String: Any] = ["prop": prop, "value": value, "target": body["target"] as? String ?? NSNull()]
                drives[prop] = d
                for frame in frames { call("__bridge.drive(prop, value, target)", d, in: frame) }
            }
            replyHandler(nil, nil)
        case "media":
            let paths = Set(body["paths"] as? [String] ?? [])
            let broken = Set(body["broken"] as? [String] ?? [])
            if !preview, kind != .url {
                media = Dictionary(uniqueKeysWithValues: paths.map { ($0, broken.contains($0) ? .distantPast : media[$0] ?? Self.stamp($0)) })
                watch()
            }
            replyHandler(nil, nil)
        case "quote":
            switch Quote.read(body["spec"] as? String ?? "", in: URL(fileURLWithPath: location).deletingLastPathComponent()) {
            case .success(let text): replyHandler(["text": text], nil)
            case .failure(let f): replyHandler(["error": f.message], nil)
            }
        case "pele":
            webView.evaluateJavaScript(Page.pele, in: frame, in: Page.world) { _ in replyHandler(nil, nil) }
        case "size":
            if kind == .image, !preview, let w = body["width"] as? Int, let h = body["height"] as? Int {
                title = "\((location as NSString).lastPathComponent) · \(w)×\(h)"
                model.setTitle(title, for: location)
            }
            replyHandler(nil, nil)
        case "record":
            if let key = body["key"] as? String {
                if body["clear"] as? Bool == true { clear(key) }
                else { record(key, JSONValue(any: body["value"] ?? NSNull())) }
            }
            replyHandler(nil, nil)
        case "changes":
            replyHandler(changesPayload(for: visitor), nil)
        case "seen":
            if shownVersion == nil {
                let prints = body["prints"] as? [String] ?? []
                sidecar.seen = Self.adding(prints, to: sidecar.seen)
                keepSeen(prints, by: nil)
            }
            replyHandler(nil, nil)
        case "propose":
            if case .object(let values) = JSONValue(any: body["values"] ?? NSNull()) { propose(values) }
            replyHandler(nil, nil)
        case "cursor":
            let device = client == nil ? "Mac" : body["touch"] as? Bool == true ? "Phone" : "Browser"
            let id = model.webServer?.device(of: client) ?? client ?? ""
            let mine = cursor(body, id: id, name: device, colour: 0)
            if client != nil { call("__bridge.point(cursor)", ["cursor": mine]) }
            model.webServer?.cursor(mine, on: location, except: client, for: .owner)
            model.webServer?.cursor(cursor(body, id: id, name: Settings.ownerName, colour: 0), on: location, except: client, for: .visitors)
            replyHandler(nil, nil)
        case "send":
            send()
            replyHandler(nil, nil)
        case "attach":
            replyHandler(nil, nil)
            guard Paths.inDrafts(location), let window = webView.window else { return }
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            panel.beginSheetModal(for: window) { [weak self] response in
                if response == .OK { self?.attach(panel.urls) }
            }
        case "freeze":
            if let session = body["send"] as? String { Freeze.current?.send(to: session.isEmpty ? nil : session) } else { Freeze.current?.cancel() }
            replyHandler(nil, nil)
        case "glass":
            let rect = (body["rect"] as? [Double]).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
            Freeze.current?.showGlass(rect)
            replyHandler(nil, nil)
        case "hover":
            if let freeze = Freeze.current {
                if let x = body["x"] as? Double, let y = body["y"] as? Double { freeze.hover(CGPoint(x: x * freeze.screen.frame.width, y: y * freeze.screen.frame.height)) } else { freeze.unhover() }
            }
            replyHandler(nil, nil)
        case "mark":
            if freezing, let freeze = Freeze.current, let id = body["id"] as? String {
                let anchor = JSONValue(any: body["anchor"] ?? NSNull())
                freeze.take(id, anchor: anchor)
                Task { await freeze.clicked(anchor) }
            }
            replyHandler(nil, nil)
        case "pin":
            let anchor = JSONValue(any: body["anchor"] ?? NSNull())
            guard freezing, let freeze = Freeze.current else {
                addComment(anchor: anchor, target: body["target"] as? String ?? "", text: body["text"] as? String ?? "")
                replyHandler(["notes": pinsJSON()], nil)
                return
            }
            let taking = freeze.taking.removeValue(forKey: body["mark"] as? String ?? "")
            freeze.describing.append(Task {
                let picture = await taking?.value
                let (target, found) = await freeze.describe(anchor, picture: picture)
                let id = addComment(anchor: anchor, target: target, text: body["text"] as? String ?? "")
                freeze.pictures[id] = picture
                freeze.landed(id, anchor: anchor, found: found)
                replyHandler(["notes": notesJSON()], nil)
            })
        case "note":
            let id = body["id"] as? String ?? ""
            switch body["action"] as? String {
            case "move":
                let anchor = JSONValue(any: body["anchor"] ?? NSNull())
                guard freezing, let freeze = Freeze.current else {
                    moveComment(id, anchor: anchor, target: body["target"] as? String ?? "")
                    replyHandler(pinsJSON(), nil)
                    return
                }
                freeze.take(id, anchor: anchor)
                let taking = freeze.taking.removeValue(forKey: id)
                freeze.describing.append(Task {
                    let picture = await taking?.value
                    let (target, found) = await freeze.describe(anchor, picture: picture)
                    moveComment(id, anchor: anchor, target: target)
                    freeze.pictures[id] = picture
                    freeze.landed(id, anchor: anchor, found: found)
                    replyHandler(notesJSON(), nil)
                })
                return
            case "edit": editComment(id, text: body["text"] as? String ?? "")
            case "done": setNote(id, done: true)
            default: deleteComment(id)
            }
            replyHandler(freezing ? notesJSON() : pinsJSON(), nil)
        case "pinning":
            pinning = false
            model.onChange()
            replyHandler(nil, nil)
        case "error":
            if let text = body["text"] as? String, !errors.contains(text), errors.count < 10 { errors.append(text) }
            replyHandler(nil, nil)
        default:
            replyHandler(nil, "unknown message \(type)")
        }
    }

    func answers(of visitor: Visitor?) -> [String: JSONValue] {
        visitor.map { sidecar.people[$0.login]?.answers ?? [:] } ?? sidecar.answers
    }

    func readyPayload(viewing: Int?, visitor: Visitor? = nil) -> [String: Any] {
        var answers = answers(of: visitor)
        if let v = viewing, let h = sidecar.history.first(where: { $0.n == v }) { answers = Sidecar.own(h) }
        var previous: [String: JSONValue]? = nil
        if viewing == nil, sidecar.version > 1, let last = sidecar.history.last { previous = visitor.map { last.people?[$0.login]?.answers ?? [:] } ?? Sidecar.own(last) }
        return [
            "answers": any(.object(answers)),
            "previous": previous.map { any(.object($0)) } ?? NSNull(),
            "status": visitor.map { sidecar.people[$0.login]?.sentAt == nil ? "open" : "sent" } ?? sidecar.status,
            "readOnly": viewing != nil || unreadable != nil || missing,
            "version": sidecar.version,
            "proposed": any(.object(sidecar.proposed)),
            "pins": pinsJSON(for: visitor),
            "people": peopleJSON(except: visitor),
        ]
    }

    func changesPayload(for visitor: Visitor?) -> [String: Any]? {
        guard !preview, shownVersion == nil, kind.isDocument, kind != .jsx, !missing, !crashedOut, unreadable == nil, let lastContent else { return nil }
        let html = kind == .html ? String(decoding: lastContent, as: UTF8.self) : wrapped(lastContent)
        let folder = URL(fileURLWithPath: location).deletingLastPathComponent().path
        let pictures = ShownFiles.paths(in: html, folder: folder, kind: kind).union(kind == .image ? [location] : [])
        return [
            "stamps": Dictionary(uniqueKeysWithValues: pictures.map { ($0, Self.stamp($0).timeIntervalSince1970) }),
            "seen": (visitor.map { sidecar.people[$0.login]?.seen } ?? sidecar.seen) ?? NSNull(),
            "looking": origin == nil ? looking : NSNull(),
        ]
    }

    func source(for client: String?) -> String? {
        guard kind == .html, let lastContent else { return nil }
        if client != nil { return model.webServer?.text(of: location) }
        let html = String(decoding: lastContent, as: UTF8.self)
        return site == nil ? html : files?.rewrite(html)
    }

    static func adding(_ prints: [String], to seen: [String]?) -> [String] {
        let known = Set(seen ?? [])
        return (seen ?? []) + prints.filter { !known.contains($0) }
    }

    func keepSeen(_ prints: [String], by visitor: Visitor?) {
        write()
        if visitor == nil, origin != nil { call("__bridge.seen(prints)", ["prints": prints]) }
        model.webServer?.seen(prints, on: location, by: visitor, except: origin)
    }

    var looking: Bool { webView.window != nil && (Env.test ? Env.front : webView.window?.isKeyWindow == true) }

    func lookingChanged() {
        if ready { call("__bridge.looking(on)", ["on": looking]) }
    }

    @objc func windowKeyChanged(_ notification: Notification) {
        if notification.object as? NSWindow === webView.window { lookingChanged() }
    }

    var person: String? { model.listing.entry(location)?.person }

    var shared: Bool { model.listing.entry(location)?.shared == true }

    func peopleJSON(except visitor: Visitor?) -> [Any] {
        var people: [[String: Any]] = sidecar.people.filter { $0.key != visitor?.login }.sorted { $0.key < $1.key }.map { _, person in
            ["name": person.name, "colour": person.colour, "answers": any(.object(person.answers)), "sent": person.sentAt != nil]
        }
        if visitor != nil { people.append(["name": Settings.ownerName, "colour": 0, "answers": any(.object(sidecar.answers)), "sent": sidecar.answered]) }
        return people
    }

    func cursor(_ body: [String: Any], id: String, name: String, colour: Int) -> [String: Any] {
        ["id": id, "name": name, "colour": colour, "anchor": body["anchor"] ?? NSNull(), "selection": body["selection"] ?? NSNull(),
         "touch": body["touch"] as? Bool == true, "tapped": body["tapped"] as? Bool == true, "at": body["at"] as? Double ?? 0, "view": body["view"] ?? NSNull(), "trail": body["trail"] ?? NSNull()]
    }

    func point(_ cursor: [String: Any], except client: String?) {
        if client != nil { call("__bridge.point(cursor)", ["cursor": cursor]) }
        model.webServer?.cursor(cursor, on: location, except: client)
    }

    struct Act {
        let number: Int
        let by: String?
        let body: [String: Any]

        func seen(by login: String?) -> [String: Any] {
            body.merging(["number": number, "own": by == login]) { _, new in new }
        }

        func replaces(_ earlier: Act) -> Bool {
            guard let kind = body["kind"] as? String, let before = earlier.body["kind"] as? String, body["path"] as? [Int] == earlier.body["path"] as? [Int] else { return false }
            return kind == before && ["field", "scroll", "move", "dragover"].contains(kind)
        }
    }

    func repeated(_ bodies: [[String: Any]], by login: String?, from client: String?) {
        let new = bodies.enumerated().map { Act(number: actNumber + $0.offset + 1, by: login, body: $0.element) }
        actNumber += new.count
        for act in new {
            if let last = acts.last, act.by == last.by, act.replaces(last) { acts.removeLast() }
            acts.append(act)
        }
        acts.removeFirst(max(0, acts.count - 2000))
        if client != nil, ready { call("__bridge.replay(acts)", ["acts": new.map { $0.seen(by: nil) }]) }
        model.webServer?.act(new, on: location, except: client)
    }

    func answered(by visitor: Visitor, _ type: String, _ body: [String: Any], _ replyHandler: @escaping @MainActor (Any?, String?) -> Void) -> Bool {
        var person = sidecar.people[visitor.login] ?? Person(name: visitor.name, colour: (sidecar.people.values.map(\.colour).max() ?? 0) + 1)
        person.name = visitor.name
        if sidecar.people[visitor.login] == nil { keep(person, of: visitor); model.webServer?.meet(on: location) }
        let mine = sidecar.comments.first { $0.id == body["id"] as? String && $0.person == visitor.login } != nil
        switch type {
        case "record":
            guard let key = body["key"] as? String else { break }
            person.answers[key] = body["clear"] as? Bool == true ? nil : JSONValue(any: body["value"] ?? NSNull())
            person.sentAt = nil
            keep(person, of: visitor)
        case "seen":
            let prints = body["prints"] as? [String] ?? []
            person.seen = Self.adding(prints, to: person.seen)
            sidecar.people[visitor.login] = person
            keepSeen(prints, by: visitor)
        case "send":
            person.sentAt = Date()
            keep(person, of: visitor)
        case "cursor":
            point(cursor(body, id: model.webServer?.device(of: origin) ?? origin ?? "", name: visitor.name, colour: person.colour), except: origin)
        case "pin":
            person.sentAt = nil
            sidecar.people[visitor.login] = person
            addComment(anchor: JSONValue(any: body["anchor"] ?? NSNull()), target: body["target"] as? String ?? "", text: body["text"] as? String ?? "", by: visitor)
            replyHandler(["notes": pinsJSON(for: visitor)], nil)
            return true
        case "note" where body["action"] as? String == "done":
            setNote(body["id"] as? String ?? "", done: true)
            replyHandler(pinsJSON(for: visitor), nil)
            return true
        case "note":
            if mine, let id = body["id"] as? String {
                person.sentAt = nil
                sidecar.people[visitor.login] = person
                switch body["action"] as? String {
                case "move": moveComment(id, anchor: JSONValue(any: body["anchor"] ?? NSNull()), target: body["target"] as? String ?? "", by: visitor)
                case "edit": editComment(id, text: body["text"] as? String ?? "", by: visitor)
                default: deleteComment(id, by: visitor)
                }
            }
            replyHandler(pinsJSON(for: visitor), nil)
            return true
        default:
            return false
        }
        replyHandler(nil, nil)
        return true
    }

    func keep(_ person: Person, of visitor: Visitor) {
        sidecar.people[visitor.login] = person
        save()
        model.onChange()
    }

    func any(_ v: JSONValue) -> Any {
        let data = (try? JSON.compact.encode(v)) ?? Data("null".utf8)
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? NSNull()
    }

    // MARK: Answers

    /// Defaults are kept apart from the user's own answers and never change the
    /// status, so opening a page alone records nothing.
    func propose(_ values: [String: JSONValue]) {
        guard shownVersion == nil, values != sidecar.proposed else { return }
        sidecar.proposed = values
        save()
    }

    func record(_ key: String, _ value: JSONValue) {
        guard shownVersion == nil else { return }
        note = nil
        sidecar.answers[key] = value
        if key == "text" { nameDraft() }
        reopen()
        save()
        model.onChange()
    }

    static func attached(_ sidecar: Sidecar) -> [String] {
        guard case .array(let files)? = sidecar.answers["files"] else { return [] }
        return files.compactMap { if case .string(let path) = $0 { return path } else { return nil } }
    }

    func attach(_ urls: [URL]) {
        for url in urls { files?.allow(url.path) }
        Task { _ = try? await run("document.dispatchEvent(new CustomEvent('bridge:attached', { detail: paths }))", ["paths": urls.map(\.path)], in: .page) }
    }

    var isDraft: Bool { model.listing.entry(location).map(model.isDraft) ?? false }

    func nameDraft() {
        guard Paths.inDrafts(location) else { return }
        var line = ""
        if case .string(let text)? = sidecar.answers["text"] {
            line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        }
        title = line.isEmpty ? Model.untitled : line
        model.setTitle(title, for: location)
    }

    func clear(_ key: String) {
        guard shownVersion == nil, sidecar.answers.removeValue(forKey: key) != nil else { return }
        if key == "text" { nameDraft() }
        note = nil
        reopen()
        save()
        model.onChange()
    }

    func reopen() {
        if sidecar.status != "open" { sidecar.status = "open"; sidecar.sentAt = nil; sidecar.collectedAt = nil; sidecar.collectedBy = nil }
    }

    var sendLabel: String { remote?.sent == true || sidecar.status == "sent" && sidecar.sentAt != nil ? "Sent" : "Send" }

    var sendToolTip: String {
        if remote?.sent == true { return "Sent" }
        guard sidecar.status == "sent", let at = sidecar.sentAt else { return "Send your answer" }
        return "Sent \(Self.clock.string(from: at))"
    }

    func send() {
        guard shownVersion == nil else { return }
        if pinning { togglePinning() }
        if person != nil { call("__bridge.send()"); return }
        sidecar.status = "sent"
        sidecar.sentAt = Date()
        sidecar.withdrawn = (sidecar.sentAnswers ?? [:]).keys.filter { sidecar.answers[$0] == nil }.sorted()
        sidecar.sentAnswers = sidecar.answers
        sidecar.collectedAt = nil
        sidecar.collectedBy = nil
        save()
        model.onChange()
        call("__bridge.status(status)", ["status": "sent"])
    }

    func answer(_ value: String) {
        guard let key = sidecar.questions.first, sidecar.questions.count == 1 else { return }
        record(key, .string(value))
        send()
        if ready { call("__bridge.apply(payload)", ["payload": readyPayload(viewing: viewingVersion)]) }
        model.markRead(location)
    }

    // MARK: Versions

    func applyShape(_ shape: String, questions: [String], api: [String] = []) {
        let before = self.shape
        self.shape = shape
        shapedContent = lastContent
        let fp = SHA256.hash(data: Data(shape.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        if sidecar.fingerprint == nil {
            sidecar.fingerprint = fp
            sidecar.questions = questions
            save()
            return
        }
        guard sidecar.fingerprint != fp else { return }
        // A page declaring keys through its own script (bridge.get/set) grew its
        // questions itself, not through a rewrite, so adopt them silently.
        let grew = Set(questions).subtracting(sidecar.questions)
        if !grew.isEmpty, Set(sidecar.questions).isSubset(of: questions), grew.isSubset(of: api) {
            sidecar.fingerprint = fp
            sidecar.questions = questions
            save()
            return
        }
        let dir = Paths.versions.appendingPathComponent(Paths.id(for: location))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? versionContent?.write(to: dir.appendingPathComponent("\(sidecar.version).html"))
        versionContent = lastContent
        var old = Version(n: sidecar.version, fingerprint: sidecar.fingerprint ?? "", at: sidecar.history.last?.at ?? sidecar.presented?.at ?? Date(),
                          answers: sidecar.answers, sentAt: sidecar.sentAt, questions: sidecar.questions)
        if !sidecar.people.isEmpty {
            old.people = sidecar.people.mapValues { person in
                var person = person
                person.seen = nil
                return person
            }
        }
        sidecar.history.append(old)
        sidecar.people = sidecar.people.mapValues { old in
            var person = Person(name: old.name, colour: old.colour)
            person.seen = old.seen
            return person
        }
        let added = questions.filter { !old.questions.contains($0) }
        let removed = old.questions.filter { !questions.contains($0) }
        bump = (lastContent, Self.changes(from: before, to: shape, added: added, removed: removed))
        sidecar.version += 1
        sidecar.fingerprint = fp
        sidecar.questions = questions
        sidecar.answers = [:]
        sidecar.sentAnswers = nil
        sidecar.withdrawn = []
        sidecar.sentAt = nil
        sidecar.collectedAt = nil
        sidecar.collectedBy = nil
        sidecar.status = "open"
        save()
        model.markUnread(location)
    }

    func checkFrames() {
        guard kind == .html, let html = lastContent.map({ String(decoding: $0, as: UTF8.self) }) else { return }
        Framing.refused(Framing.sources(in: html)) { found in
            Task { @MainActor in for (src, why) in found { self.call("__bridge.frameRefused(url, why)", ["url": src, "why": why]) } }
        }
    }

    static func questionChanges(added: [String], removed: [String]) -> [String] {
        (added.isEmpty ? [] : ["asks " + added.joined(separator: ", ")]) + (removed.isEmpty ? [] : ["no longer asks " + removed.joined(separator: ", ")])
    }

    static func changes(from old: String?, to new: String, added: [String], removed: [String]) -> String {
        var parts = questionChanges(added: added, removed: removed)
        let decode = { (s: String?) -> [String: [String]] in
            guard let d = s?.data(using: .utf8), let rows = (try? JSONSerialization.jsonObject(with: d)) as? [[Any]] else { return [:] }
            return Dictionary(rows.compactMap { r in (r.first as? String).map { ($0, (r.last as? [String]) ?? []) } }, uniquingKeysWith: { a, _ in a })
        }
        let a = decode(old), b = decode(new)
        for k in b.keys.sorted() { if let was = a[k], let now = b[k], was != now { parts.append("\(k) offered \(was.joined(separator: " ")), now \(now.joined(separator: " "))") } }
        return parts.isEmpty ? "the options changed" : parts.joined(separator: "; ")
    }

    func showVersion(_ n: Int) {
        guard kind.isDocument, kind != .jsx, n >= 1, n <= sidecar.version else { return }
        if n == sidecar.version { load(); return }
        let file = Paths.versions.appendingPathComponent(Paths.id(for: location)).appendingPathComponent("\(n).html")
        guard let data = try? Data(contentsOf: file) else { return }
        viewingVersion = n
        ready = false
        loadDocument(kind == .html ? String(decoding: data, as: UTF8.self) : wrapped(data))
    }

    // A wrapped document is based on its directory, not on itself: an image page
    // whose base URL is the image would fetch the document's own cache entry for its <img>.
    // Everything goes through loadFileURL because it is the only load that grants
    // the web content process read access to local files (images by absolute path).
    func loadDocument(_ html: String) {
        if let site, let files {
            webView.loadHTMLString(files.rewrite(html), baseURL: site)
            return
        }
        let file = URL(fileURLWithPath: location)
        if kind == .html && html == String(decoding: lastContent ?? Data(), as: UTF8.self) {
            webView.loadFileURL(file, allowingReadAccessTo: URL(fileURLWithPath: "/"))
            return
        }
        let dir = Paths.builds.appendingPathComponent(Paths.id(for: location))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("document.html")
        let base = "<base href=\"\(file.deletingLastPathComponent().absoluteString)\">"
        let withBase = html.range(of: "<head>").map { html.replacingCharacters(in: $0, with: "<head>" + base) } ?? base + html
        try? Data(withBase.utf8).write(to: out, options: .atomic)
        webView.loadFileURL(out, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    }

    // Markdown, text, SVG and images are wrapped in HTML so the same runtime
    // (patching, versions) applies to them.
    func wrapped(_ data: Data?) -> String {
        let name = (location as NSString).lastPathComponent
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;") }
        func doc(_ title: String, _ body: String) -> String {
            "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>\(esc(title))</title></head><body>\(body)</body></html>"
        }
        let text = String(decoding: data ?? Data(), as: UTF8.self)
        func head(_ source: String) -> String {
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            return "<div class=\"doc-text-head\"><span class=\"muted\">\(words) words · \(text.count) characters</span><button data-copy=\"#\(source)\" class=\"primary\">Copy</button></div>"
        }
        switch kind {
        case .md:
            let heading = text.split(separator: "\n").first { $0.hasPrefix("# ") }.map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) } ?? name
            return doc(heading, "\(head("markdown-source"))<div class=\"bridge-md\"></div><template id=\"markdown-source\">\(esc(text))</template>")
        case .diff:
            return doc(name, "<div class=\"doc-text-head doc-diff-head\"><button data-copy=\"#text-source\" class=\"primary\">Copy</button></div><pre><code class=\"language-diff\">\(esc(text))</code></pre><template id=\"text-source\">\(esc(text))</template>")
        case .text:
            return doc(name, "\(head("text-source"))<pre class=\"draft doc-text\">\(esc(text))</pre><template id=\"text-source\">\(esc(text))</template>")
        case .mail:
            let lines = text.components(separatedBy: "\n")
            var fields: [(String, String)] = []
            var body = text
            if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
                fields = lines[1..<end].compactMap { line in
                    let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard pair.count == 2 else { return nil }
                    let value = pair[1]
                    let quoted = value.count > 1 && (value.hasPrefix("\"") && value.hasSuffix("\"") || value.hasPrefix("'") && value.hasSuffix("'"))
                    return (pair[0].lowercased(), quoted ? String(value.dropFirst().dropLast()) : value)
                }
                body = lines[(end + 1)...].joined(separator: "\n")
            }
            let subject = fields.first { $0.0 == "subject" }?.1
            let rows = [("to", "To"), ("subject", "Subject")].compactMap { key, label in
                fields.first { $0.0 == key }.map { "<dt>\(label)</dt><dd>\(esc($0.1))</dd>" }
            }.joined()
            return doc(subject ?? BridgeEntry.defaultTitle(location), "<div class=\"doc-mail-head\"><dl>\(rows)</dl><button data-copy=\"#mail-body\" class=\"primary\">Copy</button></div><div class=\"bridge-md doc-mail-body\" id=\"mail-body\"></div><template id=\"markdown-source\">\(esc(body))</template>")
        case .svg:
            return doc(name, "<div class=\"doc-svg\">\(text)</div>")
        case .image:
            let stamp = (try? FileManager.default.attributesOfItem(atPath: location)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let src = URL(fileURLWithPath: location).absoluteString + "?v=\(Int(stamp))"
            return doc(name, "<figure class=\"doc-image\"><img src=\"\(esc(src))\" alt=\"\(esc(name))\"></figure>")
        default:
            return text
        }
    }

    static func mailFont() -> String {
        let file = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Containers/com.apple.mail/Data/Library/Preferences/com.apple.mail.plist")
        let settings = (try? Data(contentsOf: file)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        let name = settings["NSFont"] as? String ?? "SFPro-Regular"
        let size = (settings["NSFontSize"] as? NSNumber)?.doubleValue ?? 14
        let family = NSFont(name: name, size: size)?.familyName ?? name
        return "font-family: '\(family)'; font-size: \(size.formatted(.number.grouping(.never)))px;"
    }

    // MARK: Commands

    static let commands: Set<String> = ["reveal", "zoom-in", "zoom-out", "zoom-reset", "previous", "next"]

    func canPerform(_ command: String) -> Bool? {
        switch command {
        case "reveal": kind != .url
        case "zoom-in", "zoom-out", "zoom-reset": true
        case "previous": (viewingVersion ?? sidecar.version) > 1
        case "next": viewingVersion != nil
        default: nil
        }
    }

    func perform(_ command: String) -> Bool {
        switch command {
        case "zoom-in": zoom = min(3, zoom + 0.1)
        case "zoom-out": zoom = max(0.5, zoom - 0.1)
        case "zoom-reset": zoom = 1
        case "reveal": if kind != .url { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: location)]) }
        case "previous": showVersion((viewingVersion ?? sidecar.version) - 1)
        case "next": showVersion((viewingVersion ?? sidecar.version) + 1)
        default: return false
        }
        return true
    }

    // MARK: Notes

    @discardableResult func addComment(anchor: JSONValue, target: String, text: String, by visitor: Visitor? = nil) -> String {
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        var comment = Comment(id: id, text: text, target: target, anchor: anchor, version: sidecar.version)
        comment.person = visitor?.login
        sidecar.comments.append(comment)
        commentsChanged(by: visitor)
        return id
    }

    func editComment(_ id: String, text: String, by visitor: Visitor? = nil) {
        guard let i = sidecar.comments.firstIndex(where: { $0.id == id }) else { return }
        sidecar.comments[i].text = text
        sidecar.mark(id, done: false)
        commentsChanged(by: visitor)
    }

    func moveComment(_ id: String, anchor: JSONValue, target: String, by visitor: Visitor? = nil) {
        guard let i = sidecar.comments.firstIndex(where: { $0.id == id }) else { return }
        sidecar.comments[i].anchor = anchor
        sidecar.comments[i].target = target
        commentsChanged(by: visitor)
    }

    func deleteComment(_ id: String, by visitor: Visitor? = nil) {
        sidecar.comments.removeAll { $0.id == id }
        commentsChanged(by: visitor)
    }

    func commentsChanged(by visitor: Visitor? = nil) {
        if visitor == nil { reopen() }
        save()
        model.onChange()
    }

    func setNote(_ id: String, done: Bool) {
        guard sidecar.comments.contains(where: { $0.id == id }) else { return }
        sidecar.mark(id, done: done)
        save(); model.onChange()
        showPins()
    }

    var canShare: Bool { model.canShare(location) }

    var canPin: Bool { person == nil ? kind != .pdf && !isDraft && !missing && viewingVersion == nil : remote?.readOnly == false }

    func togglePinning() {
        pinning.toggle()
        call("__bridge.cursor(pin); __bridge.pinning(on)", ["pin": Freeze.pin, "on": pinning])
        model.onChange()
    }

    var isWriting: Bool {
        get async { (try? await run("return __bridge.writing()", [:], in: person == nil ? Page.world : .page))?.boolValue == true }
    }

    func pinsJSON(for visitor: Visitor? = nil) -> [Any] {
        sidecar.openComments.filter { Freeze.onElement($0.anchor) }.map { note in
            var pin: [String: JSONValue] = ["id": .string(note.id), "text": .string(note.text), "anchor": note.anchor]
            if note.person != visitor?.login {
                pin["by"] = .string(sidecar.name(of: note.person) ?? Settings.ownerName)
                pin["colour"] = .number(Double(note.person.flatMap { sidecar.people[$0]?.colour } ?? 0))
            }
            return any(.object(pin))
        }
    }

    func showPins() {
        call("__bridge.pins(list)", ["list": pinsJSON()])
    }

    func notesJSON() -> [Any] {
        sidecar.comments.map { any(.object(["id": .string($0.id), "text": .string($0.text), "anchor": $0.anchor])) }
    }

    func startFreeze() {
        sidecar.comments = []
        call("__bridge.reset()")
    }

    // MARK: Plumbing

    func call(_ code: String, _ arguments: [String: Any] = [:], in frame: WKFrameInfo? = nil) {
        Task { @MainActor in _ = try? await run(code, arguments, in: person == nil ? Page.world : .page, frame: frame) }
    }

    func run(_ code: String, _ arguments: [String: Any], in world: WKContentWorld, frame: WKFrameInfo? = nil) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(code, arguments: arguments, in: frame, in: world) { result in
                switch result {
                case .success(let value): continuation.resume(returning: JSONValue(any: value))
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
    }

    func evaluate(_ code: String) async throws -> JSONValue {
        if code.hasPrefix("@frame ") {
            guard let frame = frames.last else { throw SocketError.io("no subframe has announced itself") }
            return try await run(String(code.dropFirst(7)), [:], in: .page, frame: frame)
        }
        let bridgeWorld = code.hasPrefix("@bridge ")
        let source = bridgeWorld ? String(code.dropFirst(8)) : code
        return try await run(source, [:], in: bridgeWorld ? Page.world : .page)
    }

    func save() {
        guard unreadable == nil, !preview else { return }
        write()
        model.deliver(self)
        share()
    }

    func write() {
        guard unreadable == nil, !preview else { return }
        let data = sidecar.data()
        lastWritten = data
        try? data.write(to: sidecarURL, options: .atomic)
    }

    func share(redraw: Bool = false) {
        guard let server = model.webServer, kind != .url else { return }
        if redraw || origin != nil, ready { call("__bridge.apply(payload)", ["payload": readyPayload(viewing: viewingVersion)]) }
        server.apply(self, except: origin)
        showBanner()
        server.listChanged()
    }

    func showBanner() {
        model.webServer?.tell(location, "__bridgePhone.show?.(banner)", ["banner": currentBanner ?? ""])
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard person != nil else { return }
        remote = nil
        pinning = false
        model.onChange()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if person != nil { ready = true; lookingChanged(); return }
        if kind == .url, !preview { let t = webView.title ?? ""; if !t.isEmpty { title = t; model.setTitle(t, for: location) } }
        if kind == .pdf { ready = true; model.onChange() }
    }

    // Local development servers (Herd, for one) use a locally generated CA the
    // system does not trust. Accept it for local development hosts only.
    static func isLocalDevelopment(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "localhost" || h == "127.0.0.1" || h == "::1" || h.hasSuffix(".test") || h.hasSuffix(".localhost")
    }

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust,
              Self.isLocalDevelopment(space.host) else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    var siteOverride: URL?

    var site: URL? {
        kind == .html ? siteOverride ?? model.listing.entry(location)?.site.flatMap(URL.init(string:)) : nil
    }

    var links: Links {
        model.listing.entry(location)?.links.flatMap(Links.init) ?? (kind == .url ? .external : .browser)
    }

    static var openedExternally: [URL] = []

    static func openExternally(_ url: URL) {
        let url = url.scheme == LocalFiles.scheme ? URL(fileURLWithPath: url.path) : url
        if Env.test { openedExternally.append(url) } else { NSWorkspace.shared.open(url) }
    }

    static func document(_ url: URL?) -> String? { url?.absoluteString.components(separatedBy: "#").first }

    static func origin(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }

    // A link that opens a new window has no target frame; createWebViewWith hands it to the browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url, let frame = action.targetFrame else {
            decisionHandler(.allow); return
        }
        if frame.isMainFrame, url.isFileURL || url.scheme == LocalFiles.scheme, Self.isOtherFile(url.path, than: [location, webView.url?.path]) {
            decisionHandler(.cancel)
            openLinked(url.path)
            return
        }
        guard !url.isFileURL else { decisionHandler(.allow); return }
        // A main frame's info reads about:blank during a fragment navigation, so the main frame goes by the web view's URL.
        let current = frame.isMainFrame ? webView.url : frame.request.url
        let samePage = url.fragment != nil && Self.document(url) == Self.document(current)
        let mode = frame.isMainFrame ? links : Self.document(current).flatMap { frameLinks[$0] } ?? .external
        let sameHost = Self.origin(url) != nil && Self.origin(url) == Self.origin(current)
        if !samePage, mode == .browser || (mode == .external && !sameHost) {
            Self.openExternally(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    static func isOtherFile(_ path: String, than shown: [String?]) -> Bool {
        var isDirectory: ObjCBool = false
        return !shown.contains(path) && FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    func openLinked(_ target: String) {
        if model.listing.entry(target) == nil, let presented = sidecar.presented {
            model.present([target], cwd: presented.cwd, session: presented.session, ground: presented.ground, links: nil, site: nil)
        }
        guard let main = (NSApp.delegate as? AppDelegate)?.window else { return }
        main.showWindow(nil)
        _ = main.select(target)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme != "about" { Self.openExternally(url) }
        return nil
    }

    var lastCrash: Date?
    var crashedOut = false

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        defer { lastCrash = Date() }
        guard let lastCrash, Date().timeIntervalSince(lastCrash) < 10 else { return load() }
        crashedOut = true
        webView.loadHTMLString("<!doctype html><html><head><title>\(title)</title><style>:root { color-scheme: light dark; font: 13px -apple-system; } p { color: GrayText; margin: 2em; }</style></head><body><p>This page crashed twice in a row, so it is not loaded again. It loads when its file changes.</p></body></html>", baseURL: nil)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        guard let window = webView.window else { return nil }
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    func dialog(_ message: String, in webView: WKWebView, buttons: [String], field: String? = nil) async -> (NSApplication.ModalResponse, String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for button in buttons { alert.addButton(withTitle: button) }
        let input = field.map { value in
            let input = NSTextField(string: value)
            input.frame.size.width = 260
            return input
        }
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        guard let window = webView.window else { return (.cancel, "") }
        let response = await alert.beginSheetModal(for: window)
        return (response, input?.stringValue ?? "")
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await dialog(message, in: webView, buttons: ["OK"])
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await dialog(message, in: webView, buttons: ["OK", "Cancel"]).0 == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let (response, text) = await dialog(prompt, in: webView, buttons: ["OK", "Cancel"], field: defaultText ?? "")
        return response == .alertFirstButtonReturn ? text : nil
    }
}

final class PageWebView: WKWebView {
    var onFiles: (([URL]) -> Void)?
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?()
    }

    func droppedFiles(_ sender: NSDraggingInfo) -> [URL] {
        guard onFiles != nil else { return [] }
        return sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFiles(sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onFiles?(urls)
        return true
    }
}
