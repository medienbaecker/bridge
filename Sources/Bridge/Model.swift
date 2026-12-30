import AppKit
import CryptoKit
import BridgeCore

/// What the middle column shows: the bridges waiting on the user, all of them, or one project's.
enum Scope: Equatable {
    case waiting, all, earlier, project(String)

    var key: String {
        switch self { case .waiting: return "waiting"; case .all: return "all"; case .earlier: return "earlier"; case .project(let p): return "project:" + p }
    }

    init(key: String) {
        if key == "all" { self = .all }
        else if key == "earlier" { self = .earlier }
        else if key.hasPrefix("project:") { self = .project(String(key.dropFirst(8))) }
        else { self = .waiting }
    }
}

final class Model {
    var listing = Listing.load() { didSet { newestFirstMemo = nil; projectNamesMemo = nil } }
    private var newestFirstMemo: [BridgeEntry]?
    private var projectNamesMemo: [String: String]?

    func newestFirst() -> [BridgeEntry] {
        if let newestFirstMemo { return newestFirstMemo }
        let sorted = listing.bridges.sorted { $0.presentedAt > $1.presentedAt }
        newestFirstMemo = sorted
        return sorted
    }

    func projectNames() -> [String: String] {
        if let projectNamesMemo { return projectNamesMemo }
        let shown = shownProjects()
        let names = Dictionary(listing.projects.map { ($0, name(ofProject: $0, clashingWith: shown)) }, uniquingKeysWith: { first, _ in first })
        projectNamesMemo = names
        return names
    }
    // Kept in the state dir rather than UserDefaults, which every state dir of a
    // bundle shares: a scope left by one harness case leaked into the next.
    static let uiFile = Paths.stateDir.appendingPathComponent("ui.json")
    static func remembered(_ key: String) -> Any? {
        guard let data = try? Data(contentsOf: uiFile), let ui = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return ui[key]
    }
    static func remember(_ value: Any?, _ key: String) {
        var ui = (try? Data(contentsOf: uiFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        ui[key] = value ?? NSNull()
        if let data = try? JSONSerialization.data(withJSONObject: ui, options: [.sortedKeys]) { try? data.write(to: uiFile, options: .atomic) }
    }
    var selected: String? { didSet { Self.remember(selected, "selected") } }
    var scope: Scope = Scope(key: Model.remembered("scope") as? String ?? "waiting") {
        didSet { Self.remember(scope.key, "scope"); if scope != oldValue { held = nil } }
    }
    /// Waiting as the user entered it. Membership is fixed on entry so that a
    /// bridge that stops waiting stays in place instead of the rows below jumping
    /// up under the cursor; new arrivals still join. Never saved.
    private var held: [String]?
    var showCrossed: Bool = Model.remembered("showCrossed") as? Bool ?? true { didSet { Self.remember(showCrossed, "showCrossed") } }
    var pages: [String: Page] = [:]
    var recent: [String] = []
    var lastShown: [String: Page.Shown] = [:]
    static let keptPages = 5
    var onChange: () -> Void = {}
    var watched: () -> Bool = { false }
    var inWindows: () -> Set<String> = { [] }
    var waiters: [Waiter] = []
    var agents: [String: ClaudeSessions.Live] = [:]
    var webServer: WebServer?
    var neighbours: Neighbours?

    func life(of session: String) -> ClaudeSessions.Life { ClaudeSessions.life(of: session, in: agents) }

    var selectedPage: Page? { selected.map { page(for: $0) } }

    func status(of entry: BridgeEntry) -> String {
        if entry.person != nil { return entry.answered == true ? "sent" : "open" }
        return pages[entry.location]?.sidecar.status ?? Sidecar.peek(Paths.sidecar(for: entry.location)).status
    }

    func bridges(in scope: Scope) -> [BridgeEntry] {
        let all = newestFirst()
        switch scope {
        case .waiting: return all.filter(waits)
        case .all: return all.filter { !$0.crossed } + (showCrossed ? all.filter { $0.crossed } : [])
        case .earlier:
            let quiet = Set(quietProjects())
            return all.filter { quiet.contains($0.project) }
        case .project(let p): return all.filter { $0.project == p && !$0.crossed } + (showCrossed ? all.filter { $0.project == p && $0.crossed } : [])
        }
    }

    func quietProjects() -> [String] {
        let open = Set(listing.bridges.filter { !$0.crossed }.map(\.project))
        let drafts = Paths.drafts.path
        return listing.projects.filter { $0 != drafts && !open.contains($0) }
    }

    var query = ""

    func shown() -> [BridgeEntry] {
        if !query.isEmpty { return matches(query) }
        guard scope == .waiting else { return bridges(in: scope) }
        let live = bridges(in: .waiting).map(\.location)
        var kept = held ?? live
        for loc in live where !kept.contains(loc) { kept.append(loc) }
        let entries = newestFirst().filter { kept.contains($0.location) }
        held = entries.map(\.location)
        return entries
    }

    /// A held row that no longer waits: answered, or crossed by its agent, since the user entered.
    func isQuiet(_ entry: BridgeEntry) -> Bool {
        scope == .waiting && (entry.crossed || status(of: entry) != "open")
    }

    func listening(_ entry: BridgeEntry) -> Bool {
        agents[entry.session] != nil || waiters.contains { $0.locations.contains(entry.location) }
    }

    func unheard(_ entry: BridgeEntry) -> String? {
        if entry.person != nil { return neighbours?.isAwake(entry.location) == true ? nil : "asleep" }
        guard !isDraft(entry), !entry.crossed, status(of: entry) == "open", !listening(entry) else { return nil }
        return life(of: entry.session) == .gone ? "session ended" : "no agent waiting"
    }

    func waits(_ entry: BridgeEntry) -> Bool { !entry.crossed && status(of: entry) == "open" && attended(entry) }

    func waitingCount(in project: String? = nil) -> Int {
        listing.bridges.filter { (project == nil || $0.project == project) && waits($0) }.count
    }


    func attended(_ entry: BridgeEntry) -> Bool {
        entry.person != nil || life(of: entry.session) != .gone
    }

    @discardableResult
    func crossEnded() -> Int {
        let endedAfter = Settings.endedAfter
        guard endedAfter > 0 else { return 0 }
        let now = Date()
        let ended = listing.bridges.filter { entry in
            !entry.crossed && entry.person == nil && !isDraft(entry) && now.timeIntervalSince(entry.presentedAt) > endedAfter
                && life(of: entry.session) == .gone
        }
        if !ended.isEmpty { cross(ended.map(\.location), true) }
        return ended.count
    }

    private var texts: [String: (modified: Date, text: String)] = [:]

    func text(of location: String) -> String {
        guard ["html", "htm", "md", "txt", "diff", "patch"].contains((location as NSString).pathExtension.lowercased()),
              let modified = (try? FileManager.default.attributesOfItem(atPath: location))?[.modificationDate] as? Date else { return "" }
        if let known = texts[location], known.modified == modified { return known.text }
        let raw = (try? String(contentsOfFile: location, encoding: .utf8)) ?? ""
        let text = raw.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        texts[location] = (modified, text)
        return text
    }

    func matches(_ query: String) -> [BridgeEntry] {
        let words = query.split(whereSeparator: \.isWhitespace)
        let names = projectNames()
        let found = newestFirst().filter { entry in
            let haystack = entry.title + " " + (names[entry.project] ?? name(ofProject: entry.project))
            let found = { (text: String) in words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
            return found(haystack) || found(haystack + " " + text(of: entry.location))
        }
        return found.filter { !$0.crossed } + found.filter(\.crossed)
    }

    func settleSelection() {
        let shown = shown()
        if let selected, shown.contains(where: { $0.location == selected }) { return }
        selected = shown.first?.location
    }

    var saves = 0

    func changed() {
        try? listing.save()
        saves += 1
        watchForUpdates()
        webServer?.listChanged()
        onChange()
        closeUnused()
    }

    var updateWatchers: [String: Watcher] = [:]
    var fingerprints: [String: SHA256.Digest] = [:]

    func watchForUpdates() {
        let open = Set(listing.bridges.filter { !$0.crossed && Kind.of($0.location) != .url }.map(\.location))
        for location in Set(updateWatchers.keys).subtracting(open) {
            updateWatchers[location] = nil
            fingerprints[location] = nil
        }
        for location in open.subtracting(updateWatchers.keys) {
            fingerprints[location] = Self.fingerprint(location)
            updateWatchers[location] = Watcher(files: [location, Paths.dataFile(for: location).path]) { [weak self] in
                self?.fileUpdated(location)
            }
        }
    }

    static func fingerprint(_ location: String) -> SHA256.Digest? {
        guard let file = try? Data(contentsOf: URL(fileURLWithPath: location)) else { return nil }
        return SHA256.hash(data: file + ((try? Data(contentsOf: Paths.dataFile(for: location))) ?? Data()))
    }

    func fileUpdated(_ location: String) {
        guard let fingerprint = Self.fingerprint(location), fingerprint != fingerprints[location] else { return }
        fingerprints[location] = fingerprint
        if !Env.test, !NSApp.isActive { Notify.updated(listing.entry(location)) }
        guard let entry = listing.entry(location), !entry.unread, !isDraft(entry), pages[location]?.looking != true, webServer?.shows(location) != true else { return }
        setUnread([location], true)
    }


    func deliver(_ page: Page) {
        var told = false
        for login in page.sidecar.people.filter({ $0.value.waitsForAgent }).keys.sorted() where handOver(page.sidecar, from: login, of: page.location) {
            page.sidecar.people[login]?.collectedAt = Date()
            told = true
        }
        if told { page.save() }
        guard let session = handOver(page.sidecar, of: page.location) else { return }
        page.collected(by: session)
    }

    func deliver(_ location: String) {
        if let page = pages[location] { return deliver(page) }
        let url = Paths.sidecar(for: location)
        let sidecar = Sidecar.peek(url)
        for login in sidecar.people.filter({ $0.value.waitsForAgent }).keys where handOver(sidecar, from: login, of: location) {
            try? Sidecar.modify(url) { $0.people[login]?.collectedAt = Date() }
        }
        guard let session = handOver(Sidecar.peek(url), of: location) else { return }
        try? Sidecar.modify(url) { $0.collect(by: session) }
    }

    func deliver(toNew sessions: Set<String>) {
        for entry in listing.bridges where sessions.contains(entry.session) { deliver(entry.location) }
    }

    func collect(_ location: String, by session: String) throws {
        if let page = pages[location] {
            if let unreadable = page.unreadable { throw unreadable }
            return page.collected(by: session)
        }
        try Sidecar.modify(Paths.sidecar(for: location)) { $0.collect(by: session) }
    }

    func setNote(_ id: String, done: Bool, on location: String) throws {
        if let page = pages[location] {
            if let unreadable = page.unreadable { throw unreadable }
            return page.setNote(id, done: done)
        }
        try Sidecar.modify(Paths.sidecar(for: location)) { $0.mark(id, done: done) }
        onChange()
    }

    private func handOver(_ s: Sidecar, of location: String) -> String? {
        guard s.answered, s.changedSinceCollected, let session = s.presented?.session,
              let agent = agents[session] ?? ClaudeSessions.live()[session],
              ClaudeSessions.post(s.handOver(location, cli: Flavor.name), to: agent) else { return nil }
        return session
    }

    private func handOver(_ s: Sidecar, from login: String, of location: String) -> Bool {
        guard let session = s.presented?.session, let agent = agents[session] ?? ClaudeSessions.live()[session] else { return false }
        return ClaudeSessions.post(s.handOver(location, from: login, owner: Settings.ownerName, cli: Flavor.name), to: agent)
    }

    func hand(_ location: String, to session: String) {
        guard listing.entry(location) != nil else { return }
        let page = page(for: location)
        page.sidecar.collectedAt = nil
        page.sidecar.collectedBy = nil
        if session.isEmpty {
            page.sidecar.presented = nil
            page.save()
        } else {
            let cwd = agents[session]?.cwd ?? page.sidecar.presented?.cwd ?? ""
            page.presented(Presentation(session: session, cwd: cwd, ground: cwd.isEmpty ? nil : Ground.current(in: cwd)))
        }
        listing.update(location) { $0.session = session }
        changed()
    }

    func page(for location: String) -> Page {
        recent.removeAll { $0 == location }
        recent.insert(location, at: 0)
        if let p = pages[location] { return p }
        let p = Page(location: location, model: self)
        pages[location] = p
        p.load()
        closeUnused()
        return p
    }

    func closeUnused() {
        let held = inWindows().union([selected].compactMap { $0 }).union(webServer?.held ?? [])
        let kept = recent.filter { !held.contains($0) && listing.entry($0)?.crossed != true }.prefix(Self.keptPages)
        for location in pages.keys where !held.contains(location) && !kept.contains(location) { close(location) }
        recent.removeAll { pages[$0] == nil }
    }

    func close(_ location: String) {
        guard let page = pages[location] else { return }
        lastShown[location] = page.shown
        page.close()
        pages[location] = nil
    }

    func present(_ locations: [String], cwd: String, session: String, ground: Ground?, links: String?, site: String?) {
        let inPages = cwd.hasPrefix(Paths.pages.path + "/") || cwd == Paths.pages.path
        let folder = inPages ? agents[session]?.cwd ?? cwd : cwd
        for loc in locations {
            let project = project(for: folder, page: loc)
            let siteChanged = listing.entry(loc)?.site != site
            if listing.entry(loc) != nil {
                listing.update(loc) { e in
                    e.presentedAt = Date(); e.unread = true; e.crossed = false; e.session = session; e.project = project; e.links = links; e.site = site
                }
            } else {
                var entry = BridgeEntry(location: loc, project: project, session: session)
                entry.links = links
                entry.site = site
                listing.bridges.append(entry)
            }
            let presentation = Presentation(session: session, cwd: cwd, ground: ground)
            if let page = pages[loc] {
                page.presented(presentation)
                if siteChanged { page.load() }
            } else {
                try? Sidecar.modify(Paths.sidecar(for: loc)) { $0.present(presentation, page: loc) }
                deliver(loc)
            }
        }
        if let first = locations.first, selected == nil || !watched() {
            selected = first
            if !shown().contains(where: { $0.location == first }) { scope = .project(project(for: folder, page: first)) }
        }
        changed()
    }

    func project(for folder: String, page location: String) -> String {
        let root = Ground.projectRoot(for: folder)
        guard listing.projects.contains(where: { $0.hasPrefix(root + "/") }), let pages = Paths.pagesFolder(of: location) else { return root }
        return pages
    }

    func cross(_ locations: [String], _ crossed: Bool) {
        for location in locations {
            if crossed { Notify.withdraw(listing.entry(location)) }
            listing.update(location) { $0.crossed = crossed; if crossed { $0.unread = false } }
        }
        changed()
    }

    func canShare(_ location: String) -> Bool {
        listing.entry(location).map { !isDraft($0) && Kind.of(location) != .url } == true && FileManager.default.fileExists(atPath: location)
    }

    func share(_ location: String, _ shared: Bool) {
        listing.update(location) { $0.shared = shared ? true : nil }
        if !shared { webServer?.dropVisitors(from: location) }
        pages[location]?.share(redraw: true)
        changed()
    }

    func remove(_ location: String) {
        forget(location)
        changed()
    }

    func forget(_ location: String) {
        Notify.withdraw(listing.entry(location))
        listing.bridges.removeAll { $0.location == location }
        webServer?.dropVisitors(from: location)
        close(location)
        lastShown[location] = nil
        if selected == location { selected = nil; settleSelection() }
    }

    @discardableResult
    func trash(_ locations: [String]) -> [(from: URL, to: URL)] {
        var moved: [(from: URL, to: URL)] = []
        for location in locations {
            forget(location)
            moved += discardFiles(of: location)
        }
        changed()
        return moved
    }

    func discardFiles(of location: String) -> [(from: URL, to: URL)] {
        let pictures = Sidecar.peek(Paths.sidecar(for: location)).comments.compactMap(\.picture).filter(Paths.inDrafts).map { URL(fileURLWithPath: $0) }
        guard Paths.owned(location) else { return discard(pictures) }
        let file = URL(fileURLWithPath: location)
        return discard([file, Paths.sidecar(for: location)] + pictures)
    }

    func sweepPictures() {
        let used = Set(listing.bridges.flatMap { entry in
            (pages[entry.location]?.sidecar ?? Sidecar.peek(Paths.sidecar(for: entry.location))).comments.compactMap(\.picture)
        })
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.drafts, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "png" && !used.contains(file.path)
            && ((try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()) < weekAgo {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func discard(_ items: [URL]) -> [(from: URL, to: URL)] {
        var moved: [(from: URL, to: URL)] = []
        for item in items where FileManager.default.fileExists(atPath: item.path) {
            var trashed: NSURL?
            if Env.test {
                let folder = Paths.stateDir.appendingPathComponent("trash").appendingPathComponent(UUID().uuidString)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let to = folder.appendingPathComponent(item.lastPathComponent)
                if (try? FileManager.default.moveItem(at: item, to: to)) != nil { trashed = to as NSURL }
            } else {
                try? FileManager.default.trashItem(at: item, resultingItemURL: &trashed)
            }
            if let trashed { moved.append((item, trashed as URL)) }
        }
        return moved
    }

    func restore(_ entries: [BridgeEntry], files: [(from: URL, to: URL)]) {
        for file in files { try? FileManager.default.moveItem(at: file.to, to: file.from) }
        listing.bridges += entries.filter { listing.entry($0.location) == nil }
        if let first = entries.first, shown().contains(where: { $0.location == first.location }) { selected = first.location }
        changed()
    }

    func reset(_ location: String) {
        remove(location)
        try? FileManager.default.removeItem(at: Paths.sidecar(for: location))
    }

    func markRead(_ location: String) {
        Notify.withdraw(listing.entry(location))
        guard listing.entry(location)?.unread == true else { return }
        listing.update(location) { $0.unread = false }
        changed()
    }

    func markUnread(_ location: String) {
        listing.update(location) { $0.unread = true; $0.presentedAt = Date() }
        changed()
    }

    func setUnread(_ locations: [String], _ unread: Bool) {
        for location in locations { listing.update(location) { $0.unread = unread } }
        changed()
    }

    static let untitled = "New Bridge"

    func isDraft(_ entry: BridgeEntry) -> Bool { Paths.inDrafts(entry.location) && entry.session.isEmpty }

    @discardableResult func newBridge() -> String? {
        let folder = Paths.drafts
        if let empty = listing.bridges.first(where: { isDraft($0) && !$0.crossed && (pages[$0.location]?.sidecar ?? Sidecar.peek(Paths.sidecar(for: $0.location))).blank }) {
            scope = .project(folder.path)
            selected = empty.location
            changed()
            return empty.location
        }
        guard let file = draft(newFile()) else { return nil }
        scope = .project(folder.path)
        selected = file
        changed()
        return file
    }

    func land(_ capture: Freeze, to session: String?) -> (draft: String?, notes: [Comment], told: Bool) {
        let file = newFile()
        var notes: [Comment] = []
        var widths: [String: CGFloat] = [:]
        for (index, var note) in capture.notes.enumerated() {
            let path = file.deletingPathExtension().appendingPathExtension("\(index + 1).png")
            if let (data, width) = capture.picture(of: index), (try? data.write(to: path)) != nil {
                note.picture = path.path
                widths[note.id] = width
            }
            notes.append(note)
        }
        if let session, tell(session, notes) { return (nil, notes, true) }
        let draft = draft(file, notes: notes, widths: widths)
        changed()
        return (draft, notes, false)
    }

    func newFile() -> URL {
        let folder = Paths.drafts
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = format.string(from: Date())
        var file = folder.appendingPathComponent("\(stamp).html")
        var number = 2
        while FileManager.default.fileExists(atPath: file.path) { file = folder.appendingPathComponent("\(stamp)-\(number).html"); number += 1 }
        return file
    }

    func draft(_ file: URL, notes: [Comment] = [], widths: [String: CGFloat] = [:]) -> String? {
        let template = Bundle.module.url(forResource: "web", withExtension: nil)!.appendingPathComponent("draft.html")
        guard var html = try? String(contentsOf: template, encoding: .utf8) else { return nil }
        if !notes.isEmpty {
            func escape(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;") }
            let list = notes.map { note in
                let image = note.picture.map { "<img src=\"\(escape($0))\" width=\"\(Int(widths[note.id] ?? 0))\" alt=\"\">" } ?? ""
                return "<li>\(image)<p>\(escape(note.text))</p></li>"
            }.joined()
            html = html.replacingOccurrences(of: "<!--capture-->", with: "<ol id=\"notes\">\(list)</ol>")
            try? Sidecar.modify(Paths.sidecar(for: file.path)) { $0.comments = notes }
        }
        guard (try? html.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        var entry = BridgeEntry(location: file.path, project: Paths.drafts.path, session: "")
        entry.title = notes.first?.text ?? Self.untitled
        entry.unread = false
        listing.bridges.append(entry)
        return file.path
    }

    func tell(_ session: String, _ notes: [Comment]) -> Bool {
        guard let agent = agents[session] else { return false }
        let text = "Bridge: The user pointed at their screen and sent you notes." + notes.enumerated().map { index, note in
            "\n\(index + 1). \"\(note.text)\"" + (note.target.isEmpty ? "" : " on \(note.target)") + (note.picture.map { ". Picture, with the number drawn on it: \($0)" } ?? "")
        }.joined()
        return ClaudeSessions.post(text, to: agent)
    }

    func lastPage(of session: String) -> BridgeEntry? {
        listing.bridges.filter { $0.session == session && !Paths.inDrafts($0.location) }.max { $0.presentedAt < $1.presentedAt }
    }

    struct Recipient {
        let session: String
        let name: String
        let page: String
        let project: String
        let projectName: String
        let busy: Bool
        var label: String { [page, projectName, busy ? "busy" : "idle"].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    func agentsByStart() -> [Recipient] {
        let sorted = agents.values.sorted { ($0.started, $0.session) < ($1.started, $1.session) }
        let roots = sorted.map { $0.cwd.isEmpty ? "" : Ground.projectRoot(for: $0.cwd) }
        return zip(sorted, roots).map { agent, root in
            Recipient(session: agent.session, name: ClaudeSessions.title(of: agent), page: lastPage(of: agent.session)?.title ?? "No page yet",
                      project: (root as NSString).lastPathComponent, projectName: root.isEmpty ? "" : name(ofProject: root, among: roots), busy: agent.life == .working)
        }
    }

    static let agentColours: [NSColor] = [.systemPink, .systemGreen, .systemPurple, .systemTeal, .systemRed, .systemIndigo, .systemMint, .systemBrown]

    static func colour(of session: String) -> NSColor {
        agentColours[colourIndex(of: session)]
    }

    static func colourIndex(of session: String) -> Int {
        session.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % agentColours.count
    }


    func setTitle(_ title: String, for location: String) {
        guard let e = listing.entry(location), e.title != title, !title.isEmpty else { return }
        listing.update(location) { $0.title = title }
        changed()
    }
}
