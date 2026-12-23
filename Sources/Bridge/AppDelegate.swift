import AppKit
import BridgeCore
import KeyboardShortcuts
import Sparkle
import UserNotifications
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuItemValidation {
    let model = Model()
    let updates = Updates()
    var server: Server?
    var window: MainWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        KeyboardShortcuts.onKeyDown(for: .freezeScreen) { [weak self] in self?.freeze() }
        _ = freezePage
        let server = Server { [self] request, reply in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.handle(request, reply: reply) }
            }
        }
        updates.onReady = { [weak self] in self?.checkUpdate() }
        _ = updates.controller
        buildMenu()
        if !Env.test, Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        window = MainWindow(model: model)
        let hidden = ProcessInfo.processInfo.environment["BRIDGE_LAUNCH_HIDDEN"] != nil
        if !hidden, Model.remembered("updatedHidden") as? Bool != true { window.showWindow(nil) }
        Model.remember(nil, "updatedHidden")
        // The socket opens only once there is a window: building the toolbar spins the
        // run loop, and a present arriving in that gap was handled against no window.
        if let reason = server.start() {
            let text = "\(Flavor.appName) could not start: \(reason)\n"
            try? text.write(to: Paths.launchError, atomically: true, encoding: .utf8)
            if ProcessInfo.processInfo.environment["BRIDGE_LAUNCHED_BY_CLI"] == nil { FileHandle.standardError.write(Data(text.utf8)) }
            exit(1)
        }
        self.server = server
        if model.scope == .waiting, model.bridges(in: .waiting).isEmpty { model.scope = .all }
        let remembered = Model.remembered("selected") as? String
        model.selected = model.listing.bridges.contains { $0.location == remembered } ? remembered : nil
        model.settleSelection()
        Settings.applyServing(model)
        model.changed()
        model.sweepPictures()
        if !hidden { window.restoreWindows() }
        Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(updateTick), userInfo: nil, repeats: true)
        Timer.scheduledTimer(timeInterval: 2, target: self, selector: #selector(waitersTick), userInfo: nil, repeats: true)
        pollWaiters()
    }

    // MARK: Waiters

    var pileupText: String?
    static let pileupCount = ProcessInfo.processInfo.environment["BRIDGE_PILEUP_COUNT"].flatMap(Int.init) ?? 10
    static let pileupBytes: UInt64 = 1_000_000_000

    @objc func waitersTick() { pollWaiters() }

    func pollWaiters() {
        let found = Waiters.all()
        let listeningBefore = Set(model.waiters.map { "\($0.pid) \($0.session)" })
        let agentsBefore = model.agents
        model.waiters = found
        model.agents = ClaudeSessions.live()
        let arrived = Set(model.agents.values.filter { agentsBefore[$0.session]?.pid != $0.pid }.map(\.session))
        if !arrived.isEmpty { model.deliver(toNew: arrived) }
        let total = found.reduce(0) { $0 + ($1.bytes ?? 0) }
        let size = total >= Self.pileupBytes ? String(format: "%.1f GB", Double(total) / 1e9) : "\(total / 1_000_000) MB"
        let text = found.count >= Self.pileupCount || total >= Self.pileupBytes
            ? "\(found.count) agent\(found.count == 1 ? "" : "s") waiting · \(size)" : nil
        if text != pileupText { pileupText = text; window?.projects.showPileup(text) }
        if Set(found.map { "\($0.pid) \($0.session)" }) != listeningBefore || model.agents != agentsBefore { window?.projects.reload(); window?.sidebar.reload() }
    }

    func applicationDidBecomeActive(_ notification: Notification) { checkUpdate() }

    func applicationDidResignActive(_ notification: Notification) { leftAt = Date() }

    // MARK: Update

    // The app stays open for days, so a build installed underneath this process
    // would otherwise go unnoticed.
    let launchedAt = Date()
    var leftAt = Date()
    var updateText: String?

    var updateReady: Bool {
        if ProcessInfo.processInfo.environment["BRIDGE_UPDATE_READY"] == "1" || updates.install != nil { return true }
        guard let exe = Bundle.main.executableURL,
              let modified = (try? FileManager.default.attributesOfItem(atPath: exe.path))?[.modificationDate] as? Date else { return false }
        return modified > launchedAt
    }

    @objc func updateTick() {
        checkUpdate()
        restartIfUnused()
        model.crossEnded()
        window?.sidebar.refreshTimes()
    }

    func checkUpdate() {
        if updateReady { if updateText == nil { updateText = "Update ready" } } else { updateText = nil }
        window?.projects.showUpdate(updateText)
    }

    var unused: Bool {
        !NSApp.isActive && Date().timeIntervalSince(leftAt) > Updates.quiet && Freeze.current == nil && !Freeze.starting && model.webServer?.watched != true
    }

    func restartIfUnused() {
        guard Updates.enabled, updateReady, unused else { return }
        Task {
            for page in model.pages.values where await page.isWriting { return }
            guard unused else { return }
            Model.remember(window.window?.isVisible != true, "updatedHidden")
            relaunchInBackground()
        }
    }

    func relaunchInBackground() {
        let app = Bundle.main.bundleURL
        if !Env.test {
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
            let version = updates.version ?? info?["CFBundleVersion"] as? String ?? ""
            let script = """
            while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
            for i in $(seq 60); do [ "$(plutil -extract CFBundleVersion raw "$2/Contents/Info.plist")" = "$3" ] && break; sleep 1; done
            open -g "$2"
            """
            let sh = Process()
            sh.executableURL = URL(fileURLWithPath: "/bin/sh")
            sh.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), app.path, version]
            sh.standardError = FileHandle.nullDevice
            try? sh.run()
        }
        NSApp.terminate(nil)
    }

    func relaunch() {
        if let install = updates.install { return install() }
        guard updateReady, let exe = Bundle.main.executableURL else { return }
        // The new process inherits this one's environment (state dir, test mode).
        let sh = Process()
        sh.executableURL = URL(fileURLWithPath: "/bin/sh")
        sh.arguments = ["-c", "sleep 1; exec \"$0\"", exe.path]
        try? sh.run()
        NSApp.terminate(nil)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let location = response.notification.request.content.userInfo["location"] as? String
        let action = response.actionIdentifier
        await MainActor.run {
            if action.hasPrefix(Notify.answerPrefix), let location {
                model.page(for: location).answer(String(action.dropFirst(Notify.answerPrefix.count)))
                return
            }
            NSApp.activate()
            window.showWindow(nil)
            _ = window.select(location)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window.window?.isVisible != true { window.showWindow(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        window.rememberWindows()
        server?.stop()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let waiting = model.newestFirst().filter(model.waits)
        guard !waiting.isEmpty else { return nil }
        let menu = NSMenu()
        for entry in waiting.prefix(12) {
            let item = menu.addItem(withTitle: entry.title, action: #selector(openFromDock(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.location
        }
        return menu
    }

    @objc func openFromDock(_ item: NSMenuItem) {
        guard let location = item.representedObject as? String else { return }
        window.showWindow(nil)
        NSApp.activate()
        _ = window.select(location)
    }

    func announce(_ location: String) {
        let page = model.page(for: location)
        Task { @MainActor in
            for _ in 0..<20 where !page.ready { try? await Task.sleep(for: .milliseconds(100)) }
            Notify.arrived(model.listing.entry(location), offers: page.offers)
        }
    }

    func handle(_ request: Request, reply: @escaping @Sendable (Response) -> Void) {
        switch request {
        case .present(let locations, let cwd, let session, let ground, let links, let site):
            let wasActive = NSApp.isActive
            let alreadyOpen = locations.allSatisfy { model.listing.entry($0).map { !$0.crossed } ?? false }
            model.present(locations, cwd: cwd, session: session, ground: ground, links: links, site: site)
            if !alreadyOpen, wasActive || Env.test { window.showWindow(nil) }
            if !Env.test, !wasActive, let loc = locations.first { announce(loc) }
            reply(.ok(.null))
        case .state:
            reply(.ok(state()))
        case .audit(let loc):
            let page = model.page(for: loc)
            let onDisk = try? Data(contentsOf: URL(fileURLWithPath: loc))
            reply(.ok(.object(["ready": .bool(page.ready), "unknownClasses": .array(page.unknownClasses.map { .string($0) }),
                               "collidingClasses": .array(page.collidingClasses.map { .string($0) }),
                               "errors": .array(page.errors.map { .string($0) }),
                               "buildFailures": .array(page.buildFailures.map { .string($0) }),
                               "version": .number(Double(page.sidecar.version)),
                               "current": .bool(onDisk != nil && page.shapedContent == onDisk),
                               "bumpedByThis": .bool(onDisk != nil && page.bump?.content == onDisk),
                               "why": page.bump.map { .string($0.why) } ?? .null])))
        case .cross(let loc):
            model.cross([loc], true); reply(.ok(.null))
        case .uncross(let loc):
            model.cross([loc], false); reply(.ok(.null))
        case .share(let loc, let shared):
            guard !shared || model.canShare(loc) else { return reply(.error("only a page made from a file can be shared")) }
            model.share(loc, shared); reply(.ok(shared ? model.webServer?.link(to: loc).map { .string($0) } ?? .null : .null))
        case .remove(let loc):
            model.remove(loc); reply(.ok(.null))
        case .reset(let loc):
            model.reset(loc); reply(.ok(.null))
        case .note(let loc, let id, let done):
            do { try model.setNote(id, done: done, on: loc); reply(.ok(.null)) } catch { reply(.error("\(error)")) }
        case .collect(let loc, let session):
            do { try model.collect(loc, by: session); reply(.ok(.null)) } catch { reply(.error("\(error)")) }
        case .js(let loc, let code):
            guard Env.test, let page = loc.map({ $0 == Paths.freezePage.path ? freezePage : model.page(for: $0) }) ?? model.selectedPage else {
                reply(.error("no page")); return
            }
            Task { @MainActor in
                do { reply(.ok(try await page.evaluate(code))) } catch { reply(.error("\(error)")) }
            }
        case .command(let name, let argument):
            guard Env.test else { reply(.error("test mode only")); return }
            let done = name == "menu" ? choose(menu: argument ?? "") : name == "settings-login" ? settingsWindow.login.performClick(nil) == () : window.perform(command: name, argument: argument)
            reply(done ? .ok(state()) : .error("\(name): unknown command, or nothing to act on"))
        case .shot(let path, let screen):
            Task { @MainActor in
                do {
                    // A tooltip is a window of the app too; one under a resting mouse would widen the union.
                    let windows = NSApp.windows.filter { $0.isVisible && !String(describing: type(of: $0)).contains("ToolTip") }
                    let r = try await Shot.capture(screen: screen, windows: windows, to: path)
                    reply(.ok(.object(["path": .string(path), "width": .number(Double(r.width)), "height": .number(Double(r.height)),
                                       "colours": .number(Double(r.colours)), "windows": .array(r.windows.map { .string($0) }),
                                       "missing": .array(r.missing.map { .string($0) }), "clipped": .bool(r.clipped),
                                       "frames": .array(r.frames.map { .string($0) }), "display": .string(r.display), "scale": .number(r.scale)])))
                } catch let error as NSError where error.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && error.code == -3801 {
                    reply(.error("\(Flavor.appName) may not capture its own window: allow it in System Settings, Privacy & Security, Screen & System Audio Recording, then relaunch it. (\(error.localizedDescription))"))
                } catch { reply(.error("\(error)")) }
            }
        case .reload(let loc):
            guard let page = model.pages[loc] else { reply(.ok(.null)); return }
            Task { @MainActor in
                await WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache], modifiedSince: .distantPast)
                page.load()
                reply(.ok(.null))
            }
        case .render(let loc, let path, let width, let site, let crop, let scale, let zoom):
            Task { @MainActor in
                do {
                    let w = width.map { CGFloat($0) } ?? model.selectedPage.map { $0.webView.bounds.width }.flatMap { $0 > 0 ? $0 : nil } ?? 760
                    let shot = try await Preview.render(loc, model: model, width: w, site: site.flatMap(URL.init(string:)), crop: crop, scale: scale.map { CGFloat($0) }, zoom: zoom.map { CGFloat($0) }, to: path)
                    var out: [String: JSONValue] = ["path": .string(path), "width": .number(Double(shot.size.width)), "height": .number(Double(shot.size.height))]
                    if crop != nil || scale != nil || zoom != nil {
                        out["origin"] = .array([.number(Double(shot.origin.x)), .number(Double(shot.origin.y))])
                        out["pixels"] = .array([.number(Double(shot.pixels.width)), .number(Double(shot.pixels.height))])
                    }
                    reply(.ok(.object(out)))
                } catch { reply(.error("\(error)")) }
            }
        case .snapshot(let path):
            guard Env.test else { reply(.error("test mode only")); return }
            Task { @MainActor in
                await Snapshot.write(window: window.window!, webView: model.selectedPage?.webView, to: path)
                reply(.ok(.string(path)))
            }
        case .quit:
            reply(.ok(.null))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { NSApp.terminate(nil) }
        }
    }

    func state() -> JSONValue {
        var out: [String: JSONValue] = ["running": .bool(true), "test": .bool(Env.test), "appHidden": .bool(NSApp.isHidden)]
        if let page = model.selectedPage {
            out["selected"] = .string(page.location)
            out["title"] = .string(page.title)
            out["offers"] = .array(page.offers.map { .array([.string($0.value), .string($0.label)]) })
            out["missing"] = .bool(page.missing)
            out["status"] = .string(page.sidecar.status)
            out["version"] = .number(Double(page.sidecar.version))
            out["viewingVersion"] = page.viewingVersion.map { .number(Double($0)) } ?? .null
            out["answers"] = .number(Double(page.sidecar.answers.count))
            out["ready"] = .bool(page.ready)
            out["zoom"] = .number(Double((page.zoom * 100).rounded() / 100))
            out["links"] = .string(page.links.rawValue)
        }
        out["agents"] = .array(model.agentsByStart().map { .string($0.label) })
        out["settings"] = settingsWindow.state()
        out["freezePanels"] = .number(Double(NSApp.windows.filter { $0 is FreezePanel && $0.isVisible }.count))
        if let freeze = Freeze.current {
            out["freezeLevel"] = .number(Double(freeze.panel.level.rawValue))
            let shown = freeze.glass.frame
            let glass: JSONValue = freeze.glass.isHidden ? .null : .array([shown.minX, freeze.screen.frame.height - shown.maxY, shown.width, shown.height].map { .number(Double($0)) })
            out["freeze"] = .object(["notes": .array(freeze.notes.map { .object(["text": .string($0.text), "target": .string($0.target), "anchor": $0.anchor]) }),
                                     "highlight": freeze.highlight.map { .array([$0.minX, $0.minY, $0.width, $0.height].map { .number(Double($0)) }) } ?? .null,
                                     "screen": .string(freeze.screen.localizedName), "screenFrame": .array([freeze.screen.frame.minX, freeze.screen.frame.minY, freeze.screen.frame.width, freeze.screen.frame.height].map { .number(Double($0)) }),
                                     "glass": glass, "veiled": .number(Double(freeze.veiled.count)), "mainVisible": .bool((window.window?.alphaValue ?? 0) > 0 && window.window?.isVisible == true), "outlineUnderPage": .bool(freeze.overlay.superview?.subviews.firstIndex(of: freeze.overlay) ?? 0 < freeze.overlay.superview?.subviews.firstIndex(of: freeze.page.webView) ?? 0),
                                     "picked": freeze.picked.map { .string($0) } ?? .null, "captures": .number(Double(freeze.captures)), "frozen": .bool(freeze.backdrop.layer?.contents != nil), "glassLeftOut": .bool(freeze.glassLeftOut),
                                     "pictures": .array(freeze.notes.map { note in freeze.pictures[note.id].map { p in .array([p.frame.minX, p.frame.minY, p.frame.width, p.frame.height].map { .number(Double($0)) }) } ?? .null })])
        }
        out["webViews"] = .number(Double(window.content.container.subviews.count))
        out["loadedPages"] = .array(model.pages.keys.sorted().map { .string($0) })
        out["webProcesses"] = .array(model.pages.values.compactMap { $0.webView.value(forKey: "_webProcessIdentifier") as? Int }.filter { $0 > 0 }.sorted().map { .number(Double($0)) })
        var limit = rlimit()
        getrlimit(RLIMIT_NOFILE, &limit)
        out["handleLimit"] = .number(Double(limit.rlim_cur))
        out["handles"] = .number(Double((0..<Int32(limit.rlim_cur)).filter { fcntl($0, F_GETFD) != -1 }.count))
        out["watcherCalls"] = .number(Double(Watcher.calls))
        out["listSaves"] = .number(Double(model.saves))
        out["refreshes"] = .number(Double(window.refreshes))
        if let w = window.window {
            out["windowVisible"] = .bool(w.isVisible)
            out["backingScale"] = .number(Double(w.backingScaleFactor))
            out["titlebarHeight"] = .number(Double(w.frame.height - w.contentLayoutRect.height))
            let f = w.frame
            out["windowFrame"] = .object(["x": .number(Double(f.minX)), "y": .number(Double(f.minY)), "width": .number(Double(f.width)), "height": .number(Double(f.height))])
            if let screen = w.screen {
                // Top-left origin, as CoreGraphics and ScreenCaptureKit have it.
                let top = screen.frame.maxY - f.maxY
                out["screenFrame"] = .object(["x": .number(Double(f.minX)), "y": .number(Double(top)), "width": .number(Double(f.width)), "height": .number(Double(f.height))])
            }
        }
        checkUpdate()
        out["openedExternally"] = .array(Page.openedExternally.map { .string($0.absoluteString) })
        out["updateReady"] = .bool(updateReady)
        out["updateText"] = updateText.map { .string($0) } ?? .null
        out["banner"] = window.bannerText.map { .string($0) } ?? .null
        let strip = window.content.banner
        out["bannerStrip"] = strip.isHidden ? .null : .object([
            "text": .string(window.content.bannerLabel.stringValue), "height": .number(Double(strip.frame.height)), "width": .number(Double(strip.frame.width)),
            "top": .number(Double((window.window?.frame.height ?? 0) - strip.convert(strip.bounds, to: nil).maxY)),
            "pageInset": .number(Double(window.content.shown?.webView.obscuredContentInsets.top ?? 0)),
        ])
        out["menu"] = menuState()
        out["undo"] = .string(window.window?.undoManager?.canUndo == true ? window.window?.undoManager?.undoMenuItemTitle ?? "" : "")
        out["redo"] = .string(window.window?.undoManager?.canRedo == true ? window.window?.undoManager?.redoMenuItemTitle ?? "" : "")
        out["pageFocused"] = .bool((window.window?.firstResponder as? NSView)?.isDescendant(of: window.content.container) == true)
        out["rowMenu"] = .array(window.rowMenuTitles.map { .string($0) })
        out["rowMenuTargets"] = .array(window.rowMenuTargets.map { .string($0) })
        out["sidebarGeometry"] = .object(window.sidebar.geometry())
        out["updateRow"] = .object(window.projects.updateGeometry())
        pollWaiters()
        out["pileupRow"] = .object(window.projects.pileupGeometry())
        out["projects"] = .object(window.projects.dump())
        out["columnWidths"] = .array(window.split.splitView.arrangedSubviews.map { .number(Double($0.frame.width)) })
        // The layout viewport starts under the titlebar, so the page's origin is offset by that inset.
        let pageBox = window.content.view.convert(window.content.view.bounds, to: nil)
        out["pageX"] = .number(Double(pageBox.minX))
        out["pageY"] = .number(Double((window.window?.frame.height ?? 0) - pageBox.maxY + window.content.view.safeAreaInsets.top))
        out["crossedShown"] = .bool(model.showCrossed)
        out["find"] = .object(["shown": .bool(window.content.findBar.shown), "text": .string(window.content.findBar.field.stringValue), "found": window.content.findBar.found.map { .bool($0) } ?? .null, "status": .string(window.content.findBar.status.stringValue)])
        out["badge"] = .string(NSApp.dockTile.badgeLabel ?? "")
        if Env.test { out["shareLink"] = MainWindow.pasteboard.string(forType: .string).map { .string($0) } ?? .null }
        out["emptyPane"] = .bool(window.content.emptyShown)
        out["listEmpty"] = .string(window.sidebar.emptyText)
        out["query"] = .string(model.query)
        let field = window.searchField
        out["searchFocused"] = .bool((window.window?.firstResponder as? NSText)?.delegate === field)
        let frame = field.convert(field.bounds, to: nil)
        out["searchFrame"] = .object(["x": .number(Double(frame.minX)), "width": .number(Double(frame.width)), "shown": .bool(field.window != nil && !field.isHiddenOrHasHiddenAncestor)])
        out["projectsDimmed"] = .bool(window.projects.table.alphaValue < 1)
        out["documentTitle"] = .string(window.docTitleView.stringValue)
        out["searchWidth"] = .number(Double(window.searchField.frame.width))
        out["documentTitleX"] = .number(Double(window.docTitleView.convert(window.docTitleView.bounds, to: nil).minX + window.docTitleView.indent))
        out["bridgesColumn"] = .array(model.shown().map { .string($0.location) })
        out["pageWindows"] = .array(window.windows.sorted { $0.key < $1.key }.map { location, w in
            let send = w.window?.toolbar?.items.first { $0.itemIdentifier == MainWindow.send }
            return .object(["location": .string(location), "title": .string(w.window?.title ?? ""), "visible": .bool(w.window?.isVisible ?? false),
                     "subtitle": .string(w.window?.subtitle ?? ""), "tabbing": .bool(w.window?.tabbingMode != .disallowed),
                     "sendEnabled": .bool(send?.isEnabled ?? false), "sendToolTip": .string(send?.toolTip ?? ""),
                     "showsPage": .bool(w.content.shown === w.page), "topLeft": .array([.number(Double(w.window?.frame.minX ?? 0)), .number(Double(w.window?.frame.maxY ?? 0))])])
        })
        out["contentShowsPage"] = .bool(window.content.shown != nil)
        out["quietRows"] = .array(model.shown().filter { model.isQuiet($0) }.map { .string($0.location) })
        out["people"] = .array((window.window?.toolbar?.items.first { $0.itemIdentifier == MainWindow.people }?.view as? Faces)?.people.map { .string($0.name) } ?? [])
        out["toolbar"] = .array(window.toolbarItems.map {
            .object(["id": .string($0.itemIdentifier.rawValue), "label": .string($0.label), "enabled": .bool($0.isEnabled), "hidden": .bool($0.isHidden), "prominent": .bool($0.style == .prominent), "toolTip": .string($0.toolTip ?? ""),
                     "symbol": .string($0.image?.accessibilityDescription ?? "")])
        })
        out["sidebar"] = .array(model.listing.projects.map { project in
            .object([
                "project": .string((project as NSString).lastPathComponent),
                "bridges": .array(model.listing.bridges.filter { $0.project == project }.sorted { $0.presentedAt > $1.presentedAt }.map { b in
                    .object([
                        "title": .string(b.title), "location": .string(b.location), "unread": .bool(b.unread),
                        "crossed": .bool(b.crossed), "status": .string(model.status(of: b)),
                        "row": .string(window.sidebar.rowText(for: b)),
                        "subtitle": window.sidebar.subtitle(for: b).map { JSONValue.string($0) } ?? .null,
                        "listening": .bool(model.listening(b)),
                    ])
                }),
            ])
        })
        return .object(out)
    }

    lazy var settingsWindow = SettingsWindow()
    lazy var freezePage: Page = {
        let file = Paths.freezePage
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Screen</title></head><body></body></html>".utf8).write(to: file)
        let page = Page(location: file.path, model: model, preview: true, freezing: true)
        page.load()
        return page
    }()

    @objc func showSettings() { settingsWindow.showWindow(nil) }

    func freeze(fromBridge: Bool = NSWorkspace.shared.frontmostApplication == .current) {
        if let open = Freeze.current { return open.cancel() }
        pollWaiters()
        let page = (NSApp.keyWindow?.windowController as? PageWindow)?.page ?? model.selectedPage
        let picked = fromBridge ? page.flatMap { model.listing.entry($0.location)?.session } : nil
        let recipients = model.agentsByStart()
        Task {
            await Freeze.start(recipients: recipients, picked: picked, page: freezePage) { [weak self] freeze, outcome in
                guard let self, outcome != .cancel else { return }
                let session: String? = if case .send(let s) = outcome { s } else { nil }
                let (draft, notes, told) = model.land(freeze, to: session)
                model.sweepPictures()
                if told, let session { return freeze.remember(notes, sentTo: session) }
                guard let draft else { return }
                if let session {
                    let name = [recipients.first { $0.session == session }?.name, model.lastPage(of: session)?.title].compactMap { $0 }.first { !$0.isEmpty }
                    model.page(for: draft).undelivered = "\(name ?? "The agent") had ended, so your notes are kept here as a draft."
                }
                model.scope = .project(Paths.drafts.path)
                model.selected = draft
                model.changed()
                if window.window?.isVisible != true { window.showWindow(nil) }
                if !Env.test { NSApp.activate() }
            }
        }
    }

    func buildMenu() {
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Bridge", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        if Updates.enabled {
            appMenu.addItem(withTitle: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "").target = updates.controller
        }
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Bridge", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Bridge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "Bridge", action: nil, keyEquivalent: "").submenu = appMenu

        func add(_ menu: NSMenu, _ title: String, _ command: String, _ key: String, _ mods: NSEvent.ModifierFlags = .command) {
            let i = menu.addItem(withTitle: title, action: #selector(MainWindow.menuCommand(_:)), keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.representedObject = command
        }

        let file = NSMenu(title: "File")
        add(file, Model.untitled, "new", "n")
        add(file, "Open in New Window", "window", "o", [.command, .option])
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(.separator())
        add(file, "Reveal in Finder", "reveal", "R", [.command, .shift])
        add(file, "Remove from List", "remove", "\u{8}")
        main.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let find = NSMenu(title: "Find")
        add(find, "Find…", "find-page", "f")
        add(find, "Find Next", "find-next", "g")
        add(find, "Find Previous", "find-previous", "G", [.command, .shift])
        add(find, "Use Selection for Find", "find-selection", "e")
        find.addItem(.separator())
        add(find, "Search Pages", "find", "f", [.command, .option])
        edit.addItem(withTitle: "Find", action: nil, keyEquivalent: "").submenu = find
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Show Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s").keyEquivalentModifierMask = [.command, .control]
        add(view, "Hide Crossed", "crossed", "c", [.command, .option])
        view.addItem(.separator())
        add(view, "Waiting", "scope-waiting", "1")
        add(view, "All", "scope-all", "2")
        add(view, "Earlier", "scope-earlier", "3")
        view.addItem(.separator())
        add(view, "Zoom In", "zoom-in", "+")
        add(view, "Zoom Out", "zoom-out", "-")
        add(view, "Actual Size", "zoom-reset", "0")
        view.addItem(.separator())
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f").keyEquivalentModifierMask = [.command, .control]
        main.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = view

        let page = NSMenu(title: "Page")
        add(page, "Send", "send", "\r")
        add(page, "Point", "point", "p", [.command, .shift])
        page.addItem(.separator())
        add(page, "Next Page", "next-page", String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option])
        add(page, "Previous Page", "previous-page", String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option])
        page.addItem(.separator())
        add(page, "Mark as Unread", "toggle-unread", "U", [.command, .shift])
        add(page, "Cross Off", "toggle-cross", "C", [.command, .shift])
        page.addItem(.separator())
        add(page, "Previous Version", "previous", "[")
        add(page, "Next Version", "next", "]")
        main.addItem(withTitle: "Page", action: nil, keyEquivalent: "").submenu = page

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windowMenu

        let help = NSMenu(title: "Help")
        help.addItem(withTitle: "Bridge on GitHub", action: #selector(openHelp), keyEquivalent: "").target = self
        main.addItem(withTitle: "Help", action: nil, keyEquivalent: "").submenu = help
        NSApp.helpMenu = help
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    @objc func menuCommand(_ sender: NSMenuItem) {
        perform(menu: sender.representedObject as? String ?? "")
    }

    @objc func openHelp() {
        NSWorkspace.shared.open(URL(string: "https://github.com/medienbaecker/bridge")!)
    }

    func perform(menu command: String) {
        switch command {
        case "point": freeze()
        case "new", "crossed", "scope-waiting", "scope-all", "scope-earlier":
            if command != "crossed" || window.window?.isVisible != true { window.showWindow(nil) }
            _ = window.perform(command: command, argument: nil)
        default: break
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(openFromDock(_:)) { return true }
        switch item.representedObject as? String {
        case nil, "new", "point", "scope-waiting", "scope-all", "scope-earlier": return true
        case "crossed":
            item.title = window.crossedTitle
            return true
        default: return false
        }
    }

    // MARK: Harness

    func menuItems(in menu: NSMenu? = NSApp.mainMenu) -> [NSMenuItem] {
        (menu?.items ?? []).flatMap { $0.submenu.map { menuItems(in: $0) } ?? ($0.isSeparatorItem || $0.isHidden || $0.isAlternate ? [] : [$0]) }
    }

    func target(of item: NSMenuItem) -> NSObject? {
        guard let action = item.action else { return nil }
        if let target = item.target as? NSObject { return target }
        let front = NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain }
        var chain: [NSObject] = []
        var responder = front?.firstResponder
        while let next = responder { chain.append(next); responder = next.nextResponder }
        if let front, !chain.contains(front) { chain.append(front) }
        chain += [front?.delegate as? NSObject, NSApp, self].compactMap { $0 }
        return chain.first { $0.responds(to: action) }
    }

    func enabled(_ item: NSMenuItem) -> Bool {
        guard let target = target(of: item) else { return false }
        return (target as? NSMenuItemValidation)?.validateMenuItem(item) ?? (target as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item) ?? true
    }

    func choose(menu command: String) -> Bool {
        guard let item = menuItems().first(where: { $0.representedObject as? String == command || $0.title == command }), enabled(item), let action = item.action else { return false }
        return NSApp.sendAction(action, to: target(of: item), from: item)
    }

    func menuState() -> JSONValue {
        .array(menuItems().map { item in
            let on = enabled(item)
            return .object(["menu": .string(item.menu?.title ?? ""), "title": .string(item.title), "command": .string(item.representedObject as? String ?? ""),
                            "enabled": .bool(on), "target": .string(target(of: item).map { String(describing: type(of: $0)) } ?? "")])
        })
    }
}
