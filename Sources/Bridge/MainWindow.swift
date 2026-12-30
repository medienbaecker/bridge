import AppKit
import WebKit
import BridgeCore

final class SplitController: NSSplitViewController {
    var optimalWidth: () -> CGFloat = { 0 }
    var onResize: () -> Void = {}
    private var snapped = false

    static let listLeast: CGFloat = 220
    static let listLeastWithoutSidebar: CGFloat = 360

    override func toggleSidebar(_ sender: Any?) {
        if splitViewItems.count == 3 {
            splitViewItems[1].minimumThickness = splitViewItems[0].isCollapsed ? Self.listLeast : Self.listLeastWithoutSidebar
        }
        super.toggleSidebar(sender)
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        onResize()
    }

    override func splitView(_ splitView: NSSplitView, constrainSplitPosition proposedPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let position = proposedPosition
        guard dividerIndex == 0, let side = splitViewItems.first, !side.isCollapsed else { return position }
        let target = optimalWidth()
        guard target >= side.minimumThickness, target <= side.maximumThickness, abs(position - target) < 10 else {
            snapped = false
            return position
        }
        if !snapped, [.leftMouseDown, .leftMouseDragged].contains(NSApp.currentEvent?.type) {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            snapped = true
        }
        return target
    }
}

final class MainWindow: NSWindowController, NSToolbarDelegate, NSWindowDelegate, NSToolbarItemValidation, NSMenuItemValidation, NSSearchFieldDelegate {
    let model: Model
    let sidebar: SidebarController
    let content = ContentController()

    static let newBridge = NSToolbarItem.Identifier("new")
    static let point = NSToolbarItem.Identifier("point")
    static let send = NSToolbarItem.Identifier("send")
    static let share = NSToolbarItem.Identifier("share")
    static let people = NSToolbarItem.Identifier("people")
    static let search = NSToolbarItem.Identifier("search")

    init(model: Model) {
        self.model = model
        self.sidebar = SidebarController(model: model)
        self.projects = ProjectsController(model: model)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Bridge"
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        // In test mode the frame is never autosaved: one saved off the screen's edge
        // would hand the harness frames cut at the display.
        if !Env.test { window.setFrameAutosaveName("Bridge.main") }
        window.center()
        // In test mode the window is centred on BRIDGE_SCREEN, a virtual screen out of the
        // user's way, or else on the largest screen, whole: the key window's screen may be
        // smaller or 1x, and the built-in one is too short.
        let named = NSScreen.screens.first { $0.localizedName == ProcessInfo.processInfo.environment["BRIDGE_SCREEN"] }
        if Env.test, let screen = named ?? NSScreen.screens.max(by: { $0.visibleFrame.width * $0.visibleFrame.height < $1.visibleFrame.width * $1.visibleFrame.height }) {
            let f = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: f.midX - window.frame.width / 2, y: f.midY - window.frame.height / 2))
        }
        super.init(window: window)
        window.delegate = self

        let split = SplitController()
        split.splitView.dividerStyle = .thin
        split.optimalWidth = { [weak projects] in projects?.optimalWidth ?? 0 }
        self.split = split
        let side = NSSplitViewItem(sidebarWithViewController: projects)
        side.minimumThickness = 180
        side.maximumThickness = 280
        side.canCollapse = true
        side.holdingPriority = NSLayoutConstraint.Priority(260)
        let list = NSSplitViewItem(contentListWithViewController: sidebar)
        list.minimumThickness = SplitController.listLeast
        list.maximumThickness = 400
        list.canCollapse = false
        list.holdingPriority = NSLayoutConstraint.Priority(255)
        // On macOS 26 the projects sidebar floats over this list, and AppKit shifted
        // the rows right without narrowing them, so the selection pill ran off the
        // edge. The list insets its own content instead (SidebarController.viewDidLayout).
        list.automaticallyAdjustsSafeAreaInsets = false
        let page = NSSplitViewItem(viewController: content)
        page.minimumThickness = 480
        page.holdingPriority = NSLayoutConstraint.Priority(240)
        page.titlebarSeparatorStyle = .none
        split.addSplitViewItem(side)
        split.addSplitViewItem(list)
        split.addSplitViewItem(page)
        let find = NSSplitViewItemAccessoryViewController()
        find.view = content.findBar
        find.isHidden = true
        find.preferredScrollEdgeEffectStyle = .soft
        page.addTopAlignedAccessoryViewController(find)
        content.findBar.onShown = { [weak find, weak content] shown in
            find?.isHidden = !shown
            content?.view.layoutSubtreeIfNeeded()
            content?.inset()
        }
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1180, height: 720))
        window.minSize = NSSize(width: 880, height: 400)
        let columns = Model.remembered("columns") as? [Double] ?? []
        let sideWidth = columns.count == 3 ? columns[0] : 200
        split.splitView.setPosition(sideWidth, ofDividerAt: 0)
        split.splitView.setPosition(sideWidth + (columns.count == 3 ? columns[1] : 260), ofDividerAt: 1)
        if columns.count == 3, columns[2] == 1 {
            list.minimumThickness = SplitController.listLeastWithoutSidebar
            side.isCollapsed = true
        }
        split.onResize = { [weak self] in
            guard let self, self.window?.isVisible == true, split.splitView.arrangedSubviews.count == 3 else { return }
            let views = split.splitView.arrangedSubviews
            let collapsed = split.splitViewItems[0].isCollapsed
            let columns: [Double] = [collapsed ? (Model.remembered("columns") as? [Double])?.first ?? 200 : views[0].frame.width, views[1].frame.width, collapsed ? 1 : 0]
            if Model.remembered("columns") as? [Double] != columns { Model.remember(columns, "columns") }
        }

        let toolbar = NSToolbar(identifier: "Bridge.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        content.view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitSearchAfterLayout), name: NSView.frameDidChangeNotification, object: content.view)
        projects.onRelaunch = { (NSApp.delegate as? AppDelegate)?.relaunch() }
        projects.onSelect = { [weak self] scope in
            guard let self, model.scope != scope || !model.query.isEmpty else { return }
            if !model.query.isEmpty { searchField.stringValue = ""; model.query = "" }
            model.scope = scope
            model.settleSelection()
            refresh()
        }
        sidebar.onRowCommand = { [weak self] command, targets in
            guard let self else { return }
            switch command {
            case "cross": cross(targets, true)
            case "uncross": cross(targets, false)
            case "remove": remove(targets)
            case "read": model.setUnread(targets, false)
            case "unread": model.setUnread(targets, true)
            case "reveal": if let t = targets.first { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: t)]) }
            case "window": for t in targets { openWindow(t) }
            default: break
            }
        }
        sidebar.onSelect = { [weak self] loc in
            guard let self, model.selected != loc else { return }
            model.selected = loc
            if let loc { model.markRead(loc) }
            refresh()
        }
        sidebar.onDragOut = { [weak self] locations, topLeft in
            for (i, location) in locations.enumerated() {
                self?.openWindow(location, at: NSPoint(x: topLeft.x + CGFloat(i) * 24, y: topLeft.y - CGFloat(i) * 24))
            }
        }
        sidebar.onDragBegan = { [weak self] locations in self?.takeSnapshots(locations) }
        sidebar.windowPreview = { [weak self] location in self?.windowPreview(location) }
        sidebar.hasSnapshot = { [weak self] location in self?.snapshots[location] != nil }
        model.onChange = { [weak self] in self?.refresh() }
        model.inWindows = { [weak self] in Set((self?.windows ?? [:]).keys) }
        model.watched = { [weak self] in self?.window?.isVisible == true && self?.window?.isMiniaturized == false && !NSApp.isHidden }
    }

    required init?(coder: NSCoder) { fatalError() }

    var split: NSSplitViewController!
    let projects: ProjectsController
    static let docTitle = NSToolbarItem.Identifier("documentTitle")
    let searchField = NSSearchField()
    lazy var searchWidth = searchField.widthAnchor.constraint(equalToConstant: 160)
    let docTitleView = TitleLabel()

    var toolbarItems: [NSToolbarItem] {
        (window?.toolbar?.items ?? []).filter { [Self.newBridge, Self.share, Self.point, Self.send].contains($0.itemIdentifier) }
    }

    var bannerText: String? { model.selectedPage?.bannerText }

    var windows: [String: PageWindow] = [:]
    var snapshots: [String: NSImage] = [:]

    func takeSnapshots(_ locations: [String]) {
        for location in locations {
            guard let web = model.pages[location]?.webView, web.window != nil, web.bounds.width > 0 else { continue }
            web.takeSnapshot(with: nil) { [weak self] image, _ in self?.snapshots[location] = image }
        }
    }

    func windowPreview(_ location: String) -> NSImage? {
        let title = model.listing.entry(location)?.title ?? (location as NSString).lastPathComponent
        let snapshot = snapshots[location]
        let width: CGFloat = 300, bar: CGFloat = 26
        let aspect = snapshot.map { min(max($0.size.height / max($0.size.width, 1), 0.5), 1.1) } ?? 0.75
        let body = NSSize(width: width, height: (width * aspect).rounded() + bar)
        let pad = SidebarController.previewPadding
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        return NSImage(size: NSSize(width: body.width + pad * 2, height: body.height + pad * 2), flipped: true) { _ in
            appearance.performAsCurrentDrawingAppearance {
                let frame = NSRect(x: pad, y: pad, width: body.width, height: body.height)
                let shape = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
                shadow.shadowBlurRadius = 14
                shadow.shadowOffset = NSSize(width: 0, height: -5)
                shadow.set()
                NSColor.windowBackgroundColor.setFill()
                shape.fill()
                NSGraphicsContext.restoreGraphicsState()
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                NSColor.underPageBackgroundColor.setFill()
                NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: bar).fill()
                let pageRect = NSRect(x: frame.minX, y: frame.minY + bar, width: frame.width, height: frame.height - bar)
                NSColor.textBackgroundColor.setFill()
                pageRect.fill()
                if let snapshot {
                    let scale = pageRect.width / snapshot.size.width
                    let source = NSRect(x: 0, y: max(snapshot.size.height - pageRect.height / scale, 0), width: snapshot.size.width, height: min(pageRect.height / scale, snapshot.size.height))
                    snapshot.draw(in: NSRect(x: pageRect.minX, y: pageRect.minY, width: pageRect.width, height: source.height * scale), from: source, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                NSGraphicsContext.restoreGraphicsState()
                for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                    color.setFill()
                    NSBezierPath(ovalIn: NSRect(x: frame.minX + 10 + CGFloat(i) * 18, y: frame.minY + bar / 2 - 6, width: 12, height: 12)).fill()
                }
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.lineBreakMode = .byTruncatingTail
                (title as NSString).draw(in: NSRect(x: frame.minX + 64, y: frame.minY + bar / 2 - 8, width: frame.width - 128, height: 16),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
                NSColor.separatorColor.setStroke()
                shape.lineWidth = 0.5
                shape.stroke()
            }
            return true
        }
    }

    func rememberWindows() {
        Model.remember(windows.map { ["location": $0.key, "frame": NSStringFromRect($0.value.window?.frame ?? .zero)] }, "windows")
    }

    func restoreWindows() {
        for saved in Model.remembered("windows") as? [[String: String]] ?? [] {
            guard let location = saved["location"], model.listing.entry(location) != nil else { continue }
            openWindow(location, frame: saved["frame"].map(NSRectFromString))
        }
    }

    func openWindow(_ location: String, at topLeft: NSPoint? = nil, frame: NSRect? = nil) {
        if let open = windows[location] {
            if let topLeft { open.window?.setFrameTopLeftPoint(topLeft) }
            open.showWindow(nil)
            return
        }
        let page = model.page(for: location)
        let pageWindow = PageWindow(page: page)
        pageWindow.onClose = { [weak self] in
            self?.windows[location] = nil
            self?.refresh()
        }
        windows[location] = pageWindow
        model.markRead(location)
        refresh()
        pageWindow.refresh()
        if let frame { pageWindow.window?.setFrame(frame, display: false) } else if topLeft == nil { place(pageWindow) }
        pageWindow.showWindow(nil)
        if let topLeft { pageWindow.window?.setFrameTopLeftPoint(topLeft) }
        lastPageWindow = pageWindow
    }

    weak var lastPageWindow: PageWindow?

    func place(_ pageWindow: PageWindow) {
        if let last = lastPageWindow?.window, last.isVisible {
            _ = pageWindow.window?.cascadeTopLeft(from: last.cascadeTopLeft(from: .zero))
        } else if let main = window {
            let pane = main.convertToScreen(content.view.convert(content.view.bounds, to: nil))
            _ = pageWindow.window?.cascadeTopLeft(from: NSPoint(x: pane.minX, y: main.frame.maxY))
        }
    }

    // MARK: Undo

    func cross(_ targets: [String], _ crossed: Bool) {
        let changing = targets.filter { model.listing.entry($0)?.crossed == !crossed }
        guard !changing.isEmpty else { return }
        model.cross(changing, crossed)
        registerUndo(crossed ? "Cross" : "Uncross") { $0.cross(changing, !crossed) }
    }

    func remove(_ targets: [String]) {
        let entries = targets.compactMap { model.listing.entry($0) }.filter { $0.person == nil }
        let targets = entries.map(\.location)
        guard !entries.isEmpty else { return }
        let name = targets.allSatisfy(Paths.owned) ? "Move to Trash" : "Remove from List"
        let files = model.trash(targets)
        registerUndo(name) { main in
            main.model.restore(entries, files: files)
            main.registerUndo(name) { $0.remove(targets) }
        }
    }

    func registerUndo(_ name: String, _ undo: @escaping (MainWindow) -> Void) {
        guard let manager = window?.undoManager else { return }
        manager.registerUndo(withTarget: self, handler: undo)
        if !manager.isUndoing, !manager.isRedoing { manager.setActionName(name) }
    }

    var shownPage: Page? { model.selectedPage.flatMap { windows[$0.location] == nil ? $0 : nil } }

    func send(_ page: Page, from window: NSWindow?) {
        guard page.isDraft else { page.send(); return }
        guard let window, let content = window.contentView else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Send to", action: nil, keyEquivalent: "").isEnabled = false
        for recipient in model.agentsByStart() {
            let item = menu.addItem(withTitle: recipient.label, action: #selector(sendTo(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [recipient.session, page.location]
        }
        if menu.items.count == 1 { menu.addItem(withTitle: "No Claude sessions running", action: nil, keyEquivalent: "").isEnabled = false }
        let mouse = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let clicked = NSApp.currentEvent.map { $0.type == .leftMouseUp || $0.type == .leftMouseDown } ?? false
        let top = content.convert(NSPoint(x: 0, y: window.contentLayoutRect.maxY), from: nil).y
        let at = clicked && content.bounds.contains(mouse) ? mouse : NSPoint(x: content.bounds.maxX - menu.size.width - 8, y: top)
        menu.popUp(positioning: nil, at: at, in: content)
    }

    @objc func sendTo(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        _ = sendDraft(pair[1], to: pair[0])
    }

    func sendDraft(_ location: String, to session: String) -> Bool {
        guard model.agents[session] != nil, model.listing.entry(location) != nil else { return false }
        let page = model.page(for: location)
        guard page.isDraft, !page.sidecar.blank else { return false }
        model.hand(location, to: session)
        if let cwd = model.agents[session]?.cwd, !cwd.isEmpty {
            let project = Ground.projectRoot(for: cwd)
            model.listing.update(location) { $0.project = project }
            model.scope = .project(project)
            model.selected = location
            model.changed()
        }
        page.undelivered = nil
        page.send()
        return true
    }

    var refreshes = 0

    func refresh() {
        refreshes += 1
        projects.reload()
        projects.table.alphaValue = model.query.isEmpty ? 1 : 0.4
        fitSearch()
        sidebar.reload()
        for (location, pageWindow) in windows where model.listing.entry(location) == nil { pageWindow.close() }
        let page = model.selectedPage
        let away = page.flatMap { windows[$0.location] }
        content.show(page: away == nil ? page : nil)
        content.showEmpty(page == nil)
        let waiting = model.waitingCount()
        NSApp.dockTile.badgeLabel = waiting > 0 ? "\(waiting)" : nil
        content.showAway(away.map { w in { w.showWindow(nil) } })
        for w in windows.values { w.refresh() }
        content.showBanner(away == nil ? page?.bannerText : nil)
        window?.toolbar?.validateVisibleItems()
        Self.showPeople(of: shownPage, in: window)
        window?.title = page?.title ?? "Bridge"
        docTitleView.show(page?.title ?? "")
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // AppKit puts the window title after the sidebar separator, over the list, and
        // handing that identifier to the second divider hangs the toolbar. So the
        // window's title is hidden and the toolbar carries its own two titles.
        [.toggleSidebar, .sidebarTrackingSeparator, Self.search, Self.newBridge, Self.docTitle, .flexibleSpace, Self.people, .space, Self.share, .space, Self.point, .space, Self.send]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == Self.search {
            let item = NSToolbarItem(itemIdentifier: id)
            searchField.placeholderString = "Page or project"
            searchField.target = self
            searchField.action = #selector(searched(_:))
            searchField.delegate = self
            searchField.toolTip = "Search pages (⌥⌘F)"
            searchWidth.isActive = true
            item.view = searchField
            item.label = "Search"
            item.isBordered = true
            return item
        }
        if id == Self.docTitle {
            let item = NSToolbarItem(itemIdentifier: id)
            docTitleView.edge = { [weak self] in (self?.content.view.convert(NSPoint.zero, to: nil).x ?? 0) + 21 }
            item.view = docTitleView
            item.label = "Document"
            return item
        }
        if id == Self.people { return Self.peopleItem() }
        let item = NSToolbarItem(itemIdentifier: id)
        item.isBordered = true
        item.target = self
        item.action = #selector(toolbarAction(_:))
        switch id {
        case Self.newBridge:
            item.label = Model.untitled; item.toolTip = "Write a bridge to an agent (⌘N)"
            item.image = Self.symbol("square.and.pencil", Model.untitled)
        case Self.point:
            item.label = "Point"
            item.image = Self.symbol("mappin.and.ellipse", "Point")
        case Self.share:
            item.label = "Share"
            Self.styleShare(item, for: nil)
        case Self.send:
            item.toolTip = "Send your answer"
            Self.styleSend(item, "Send", in: window)
        default: return nil
        }
        return item
    }

    /// A bordered item is as wide as its image, and symbols differ in width, so every
    /// toolbar symbol gets one size to keep the capsule the same in every state.
    static func symbol(_ name: String, _ description: String) -> NSImage? {
        guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) else { return nil }
        // Drawn into a fixed canvas because a symbol image keeps its own width whatever `size` says.
        let canvas = NSSize(width: 24, height: 18)
        let image = NSImage(size: canvas, flipped: false) { rect in
            let size = glyph.size
            let at = NSRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height)
            glyph.draw(in: at, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    static func sendImage(_ state: String) -> NSImage? {
        state == "Sent" ? symbol("clock", "Sent") : symbol("paperplane", "Send")
    }

    static func style(_ item: NSToolbarItem, prominent: Bool, in window: NSWindow?) {
        item.style = prominent && window?.isMainWindow == true ? .prominent : .plain
    }

    static func styleSend(_ item: NSToolbarItem, _ state: String, enabled: Bool = true, in window: NSWindow?) {
        item.label = state
        item.title = state == "Sent" ? "Sent" : "Send"
        item.image = sendImage(state)
        style(item, prominent: enabled && state != "Sent", in: window)
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.send: return Self.validateSend(item, for: shownPage, in: window)
        case Self.point: Self.stylePoint(item, for: shownPage, in: window); return true
        case Self.share: Self.styleShare(item, for: shownPage); return shownPage?.canShare == true
        default: return true
        }
    }

    static func point(_ page: Page?) {
        guard let page, page.canPin else { (NSApp.delegate as? AppDelegate)?.freeze(); return }
        page.togglePinning()
    }

    static func stylePoint(_ item: NSToolbarItem, for page: Page?, in window: NSWindow?) {
        let on = page?.pinning == true
        style(item, prominent: on, in: window)
        item.toolTip = page?.canPin == true ? (on ? "Stop pinning notes on this page" : "Pin notes on this page") : "Point at something on screen"
    }

    static func peopleItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: people)
        item.label = "People"
        item.view = Faces()
        item.isBordered = false
        item.isHidden = true
        return item
    }

    static func showPeople(of page: Page?, in window: NSWindow?) {
        guard let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == people }), let faces = item.view as? Faces else { return }
        faces.show(page.flatMap { $0.person == nil ? $0.model.webServer?.present(on: $0, for: nil) : $0.remote?.here } ?? [], on: page)
        item.isHidden = faces.people.isEmpty
    }

    static let pasteboard = Env.test ? NSPasteboard(name: .init("com.medienbaecker.bridge.test")) : .general

    static let sharedToolTip = "Shared: others on your Tailscale can open this page"

    static func styleShare(_ item: NSToolbarItem, for page: Page?) {
        let on = page?.shared == true
        item.image = symbol(on ? "person.2.fill" : "person.2", "Share")
        item.toolTip = on ? sharedToolTip : "Share this page and copy its link"
    }

    func clickShare(_ page: Page, in window: NSWindow?) {
        let link = model.webServer?.link(to: page.location)
        if !page.shared { _ = share(page.location, link == nil ? "settings" : "share"); return }
        let menu = NSMenu()
        func add(_ title: String, _ command: String) {
            let item = menu.addItem(withTitle: title, action: #selector(shareCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [command, page.location]
        }
        if link == nil { add("Set Up Sharing in Settings…", "settings") } else { add("Copy Link", "share") }
        add("Stop Sharing", "unshare")
        guard let window, let button = Self.shareButton(in: window.contentView?.superview) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY : 0), in: button)
    }

    static func shareButton(in view: NSView?) -> NSView? {
        guard let view else { return nil }
        if view.toolTip == sharedToolTip { return view }
        return view.subviews.lazy.compactMap { shareButton(in: $0) }.first
    }

    @objc func shareCommand(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        _ = share(pair[1], pair[0])
    }

    func share(_ location: String, _ command: String) -> Bool {
        switch command {
        case "settings": (NSApp.delegate as? AppDelegate)?.showSettings()
        case "unshare": model.share(location, false)
        default:
            let already = model.listing.entry(location)?.shared == true
            model.share(location, true)
            guard let link = model.webServer?.link(to: location) else { return false }
            Self.pasteboard.clearContents()
            Self.pasteboard.setString(link, forType: .string)
            model.pages[location]?.call("__bridge.toast(text)", ["text": already ? "Link copied" : "Shared, link copied"])
        }
        return true
    }

    static func validateSend(_ item: NSToolbarItem, for page: Page?, in window: NSWindow?) -> Bool {
        let enabled = page.map(canSend) ?? false
        styleSend(item, page?.sendLabel ?? "Send", enabled: enabled, in: window)
        item.toolTip = page.map { $0.isDraft ? "Pick the agent it goes to" : $0.sendToolTip } ?? "Send your answer"
        return enabled
    }

    static func canSend(_ page: Page) -> Bool {
        if page.isDraft { return !page.sidecar.blank }
        if page.person != nil { return page.remote?.readOnly == false }
        return page.viewingVersion == nil
    }

    @objc func fitSearchAfterLayout() {
        DispatchQueue.main.async { [weak self] in self?.fitSearch() }
    }

    func fitSearch() {
        guard searchField.window != nil else { return }
        let start = searchField.convert(NSPoint.zero, to: nil).x
        let page = content.view.convert(NSPoint.zero, to: nil).x
        let width = max((page - start - Self.composeRoom).rounded(.down), 80)
        if searchWidth.constant != width { searchWidth.constant = width }
    }

    static let composeRoom: CGFloat = 52

    @objc func searched(_ sender: NSSearchField) {
        search(sender.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === searchField, [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:))].contains(selector), !sidebar.roots.isEmpty else { return false }
        window?.makeFirstResponder(sidebar.outline)
        if sidebar.outline.selectedRowIndexes.isEmpty { sidebar.step(1) }
        return true
    }

    func search(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard query != model.query else { return }
        model.query = query
        model.settleSelection()
        refresh()
    }

    @objc func toolbarAction(_ sender: NSToolbarItem) {
        _ = perform(command: sender.itemIdentifier.rawValue, argument: nil)
    }

    @objc func menuCommand(_ sender: NSMenuItem) {
        _ = perform(command: sender.representedObject as? String ?? "", argument: nil)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let command = item.representedObject as? String else { return true }
        let page = model.selectedPage
        let entry = model.selected.flatMap { model.listing.entry($0) }
        switch command {
        case "cross": return entry.map { !$0.crossed } ?? false
        case "uncross": return entry?.crossed ?? false
        case "toggle-cross":
            item.title = entry?.crossed == true ? "Uncross" : "Cross Off"
            return entry != nil
        case "toggle-unread":
            item.title = entry?.unread == true ? "Mark as Read" : "Mark as Unread"
            return entry != nil
        case "next-page", "previous-page": return !sidebar.roots.isEmpty
        case "find-page", "find-selection": return shownPage != nil
        case "find-next", "find-previous": return shownPage != nil && content.findBar.canStep
        case "scope-waiting", "scope-all", "scope-earlier":
            item.state = model.query.isEmpty && model.scope.key == command.dropFirst(6) ? .on : .off
            return true
        case "crossed":
            item.title = crossedTitle
            return true
        case "remove":
            item.title = page.map { targets($0).allSatisfy(Paths.owned) } ?? false ? "Move to Trash" : "Remove from List"
            return entry != nil && entry?.person == nil
        case "send": return Freeze.current == nil && toolbarItems.first { $0.itemIdentifier.rawValue == command }.map(validateToolbarItem) ?? false
        case "zoom-in", "zoom-out", "zoom-reset": return shownPage != nil
        case "window": return page != nil
        default: return Page.commands.contains(command) ? page?.canPerform(command) ?? false : true
        }
    }

    var crossedTitle: String { model.showCrossed ? "Hide Crossed" : "Show Crossed" }

    func focusDraft() {
        guard let page = shownPage, page.isDraft else { return }
        window?.makeFirstResponder(page.webView)
        page.call("document.getElementById('text').focus()")
    }

    func perform(command: String, argument: String?) -> Bool {
        if command == "relaunch" { (NSApp.delegate as? AppDelegate)?.relaunch(); return true }
        switch command {
        case "select": return select(argument)
        case "tick": (NSApp.delegate as? AppDelegate)?.updateTick(); return true
        case "look": (NSApp.delegate as? AppDelegate)?.updates.controller.updater.checkForUpdatesInBackground(); return true
        case "cleanup": model.crossEnded(); return true
        case "new": model.newBridge(); focusDraft(); return true
        case "undo": window?.undoManager?.undo(); return true
        case "redo": window?.undoManager?.redo(); return true
        case "settings": (NSApp.delegate as? AppDelegate)?.showSettings(); return true
        case "freeze": (NSApp.delegate as? AppDelegate)?.freeze(fromBridge: argument == "front"); return true
        case "point": Self.point(shownPage); return true
        case "unshare-page": guard let page = shownPage else { return false }; return share(page.location, "unshare")
        case "share": guard let page = shownPage else { return false }; clickShare(page, in: window); return true
        case "banner-answer": guard let page = shownPage, let argument else { return false }; page.answer(argument); return true
        case "freeze-mark":
            let n = (argument ?? "").split(separator: " ").compactMap { Double($0) }
            guard let freeze = Freeze.current, n.count == 2 || n.count == 4 else { return false }
            let points = stride(from: 0, to: n.count, by: 2).map { [n[$0], n[$0 + 1]] }
            freeze.page.call("""
                const fire = (type, [x, y], buttons) => {
                  const target = document.elementFromPoint(x, y);
                  target.dispatchEvent(new (type === 'click' ? MouseEvent : PointerEvent)(type, { bubbles: true, cancelable: true, clientX: x, clientY: y, button: 0, buttons }));
                };
                fire('pointerdown', points[0], 1);
                if (points[1]) fire('pointermove', points[1], 1);
                fire('pointerup', points[points.length - 1], 0);
                fire('click', points[points.length - 1], 0);
                """, ["points": points])
            return true
        case "freeze-hover":
            let n = (argument ?? "").split(separator: " ").compactMap { Double($0) }
            guard let freeze = Freeze.current, n.count == 2 else { return false }
            freeze.hover(CGPoint(x: n[0], y: n[1]))
            return true
        case "freeze-note":
            guard let freeze = Freeze.current else { return false }
            freeze.page.call("""
                const box = document.querySelector('.bridge-composer:popover-open textarea');
                box.value = text;
                box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
                """, ["text": argument ?? ""])
            return true
        case "freeze-send":
            guard let freeze = Freeze.current, let n = argument.flatMap(Int.init) else { return false }
            freeze.page.call("document.querySelectorAll('.bridge-agents button')[n].click()", ["n": n])
            return true
        case "hide":
            NSApp.hide(nil)
            return true
        case "freeze-scroll":
            let parts = (argument ?? "").split(separator: " ").compactMap { Double($0) }
            guard parts.count == 4, let freeze = Freeze.current, let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(-parts[3]), wheel2: Int32(-parts[2]), wheel3: 0) else { return false }
            scroll.location = freeze.global(CGPoint(x: parts[0], y: parts[1]))
            guard let event = NSEvent(cgEvent: scroll) else { return false }
            freeze.panel.sendEvent(event)
            return true
        case "freeze-cancel":
            guard let freeze = Freeze.current else { return false }
            freeze.page.call("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }))")
            return true
        case "resize":
            let parts = (argument ?? "").split(separator: " ").compactMap { Double($0) }
            guard parts.count == 2, let w = window else { return false }
            var f = w.frame
            f.size = NSSize(width: parts[0], height: parts[1])
            w.setFrame(f, display: true)
            w.layoutIfNeeded()
            return true
        case "sidebarwidth":
            guard let w = argument.flatMap(Double.init) else { return false }
            split.splitViewItems[0].minimumThickness = w; split.splitViewItems[0].maximumThickness = w; window?.layoutIfNeeded()
            return true
        case "listwidth":
            guard let w = argument.flatMap(Double.init) else { return false }
            split.splitView.setPosition((split.splitViewItems[0].isCollapsed ? 0 : split.splitView.arrangedSubviews[0].frame.maxX) + w, ofDividerAt: 1); window?.layoutIfNeeded()
            return true
        case "dragout":
            let parts = (argument ?? "").split(separator: " ").map(String.init)
            guard parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else { return false }
            sidebar.onDragOut([parts[0]], NSPoint(x: x, y: y)); return true
        case "closewindow": guard let w = argument.flatMap({ windows[$0] }) else { return false }; w.close(); return true
        case "project": model.scope = Scope(key: argument ?? "waiting"); model.settleSelection(); refresh(); return true
        case "find": window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(searchField); return true
        case "searchdown": return control(searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        case "scope-waiting", "scope-all", "scope-earlier": projects.onSelect(Scope(key: String(command.dropFirst(6)))); return true
        case "next-page": sidebar.step(1); return true
        case "previous-page": sidebar.step(-1); return true
        case "find-page":
            guard let web = shownPage?.webView else { return false }
            content.findBar.open(in: web, text: argument); return true
        case "find-selection":
            guard let web = shownPage?.webView else { return false }
            content.findBar.useSelection(in: web); return true
        case "find-next": content.findBar.step(backwards: false); return true
        case "find-previous": content.findBar.step(backwards: true); return true
        case "search": searchField.stringValue = argument ?? ""; search(argument ?? ""); return true
        case "crossed": model.showCrossed = argument == nil ? !model.showCrossed : argument == "show"; model.settleSelection(); refresh(); return true
        default: break
        }
        guard let page = model.selectedPage else { return false }
        switch command {
        case "window": openWindow(page.location); return true
        case "send":
            guard windows[page.location] == nil else { return false }
            send(page, from: window)
        case "attach":
            guard let argument else { return false }
            page.attach([URL(fileURLWithPath: argument)])
        case "sendto": if !sendDraft(page.location, to: argument ?? "") { return false }
        case "cross": cross(targets(page), true); return true
        case "uncross": cross(targets(page), false); return true
        case "toggle-cross":
            let chosen = targets(page)
            cross(chosen, !chosen.allSatisfy { model.listing.entry($0)?.crossed == true }); return true
        case "toggle-unread":
            let chosen = targets(page)
            model.setUnread(chosen, !chosen.allSatisfy { model.listing.entry($0)?.unread == true }); return true
        case "remove": remove(targets(page)); return true
        case "undelivered": page.undelivered = argument
        case "select-add":
            guard let argument else { return false }
            let row = sidebar.row(for: argument)
            guard row >= 0 else { return false }
            sidebar.outline.selectRowIndexes([row], byExtendingSelection: true)
        case "rowmenu-at":
            // Goes through the same override AppKit calls for a real right-click.
            guard let argument else { return false }
            let outline = sidebar.outline
            var point: NSPoint
            if argument == "empty" {
                point = outline.convert(NSPoint(x: 20, y: outline.bounds.height - 4), to: nil)
            } else {
                let row = sidebar.row(for: argument)
                guard row >= 0 else { return false }
                let rect = outline.rect(ofRow: row)
                point = outline.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            }
            guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
            let menu = outline.menu(for: event)
            rowMenuTitles = (menu?.items ?? []).filter { !$0.isSeparatorItem }.map { $0.title }
            rowMenuTargets = (menu?.items.first?.representedObject as? [Any])?.dropFirst().first as? [String] ?? []
        case "swipe":
            guard let argument else { return false }
            let row = sidebar.row(for: argument)
            guard row >= 0 else { return false }
            rowMenuTitles = [true, false].flatMap { sidebar.swipeActions(forRow: row, leading: $0).map(\.title) }
        case "swipeclick":
            guard let argument, let window, let index = Int(argument), let row = sidebar.outline.openSwipeRow else { return false }
            let button = row.tray.subviews[index]
            let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
            sidebar.outline.mouseDown(with: event)
            return true
        case "click":
            guard let argument, let window else { return false }
            let at = argument.split(separator: " ").compactMap { Double($0) }
            let web = page.webView, top = at[1] + web.obscuredContentInsets.top
            let point = web.convert(NSPoint(x: at[0], y: web.isFlipped ? top : web.bounds.height - top), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
                if type == .leftMouseDown { web.mouseDown(with: event) } else { web.mouseUp(with: event) }
            }
        case "swipeopen":
            rowMenuTitles = sidebar.outline.swipeOpenTitles
        case "gesture":
            guard let argument, let window else { return false }
            let parts = argument.split(separator: " ")
            let row = sidebar.row(for: String(parts[0]))
            let distance = Int32(parts[1]) ?? -120
            guard row >= 0 else { return false }
            let rect = sidebar.outline.convert(sidebar.outline.rect(ofRow: row), to: nil)
            let point = NSPoint(x: rect.midX, y: rect.midY)
            let screen = window.convertPoint(toScreen: point)
            let flipped = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
            func send(_ phase: Int64, _ dx: Int32) {
                guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else { return }
                cg.location = flipped
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
                cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
                cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                guard let event = NSEvent(cgEvent: cg) else { return }
                sidebar.outline.scrollWheel(with: event)
            }
            if parts.count > 2, parts[2] == "release" { send(4, 0); return true }
            send(1, 0)
            for _ in 0..<12 { send(2, distance / 12) }
            if parts.count < 3 || parts[2] != "hold" { send(4, 0) }
            return true
        case "listkey":
            let code: UInt16 = argument == "delete" ? 51 : 36
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber, context: nil, characters: code == 51 ? "\u{7f}" : "\r", charactersIgnoringModifiers: code == 51 ? "\u{7f}" : "\r", isARepeat: false, keyCode: code) else { return false }
            sidebar.outline.keyDown(with: event)
        case "rowmenu":
            guard let argument else { return false }
            let row = sidebar.row(for: argument)
            guard row >= 0, let menu = sidebar.contextMenu(forRow: row) else { return false }
            rowMenuTitles = menu.items.filter { !$0.isSeparatorItem }.map { $0.title + ($0.keyEquivalent.isEmpty ? "" : " (" + ($0.keyEquivalentModifierMask.contains(.option) ? "⌥" : "") + ($0.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "") + "⌘" + ($0.keyEquivalent == "\u{8}" ? "⌫" : $0.keyEquivalent.uppercased()) + ")") }
        case "close": window?.performClose(nil)
        case "sidebar": window?.contentViewController.map { ($0 as? NSSplitViewController)?.toggleSidebar(nil) }
        case "front":
            Env.front = argument == "on"
            model.pages.values.forEach { $0.lookingChanged() }
        case "scrollers": sidebar.outline.enclosingScrollView?.scrollerStyle = argument == "legacy" ? .legacy : .overlay
        default: guard page.perform(command) else { return false }
        }
        refresh()
        return true
    }

    var rowMenuTitles: [String] = []
    var rowMenuTargets: [String] = []

    func targets(_ page: Page) -> [String] {
        let selected = sidebar.selectedLocations
        return selected.count > 1 ? selected : [page.location]
    }

    func select(_ location: String?) -> Bool {
        guard let location = location.map({ Paths.resolve($0, relativeTo: "/") }), let entry = model.listing.entry(location) else { return false }
        if !model.shown().contains(where: { $0.location == location }) { model.scope = .project(entry.project) }
        model.selected = location
        model.markRead(location)
        refresh()
        windows[location]?.showWindow(nil)
        return true
    }

    func windowDidBecomeMain(_ notification: Notification) { window?.toolbar?.validateVisibleItems() }
    func windowDidResignMain(_ notification: Notification) { window?.toolbar?.validateVisibleItems() }

    func windowDidBecomeKey(_ notification: Notification) {
        if let loc = model.selected { model.markRead(loc) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        shownPage?.closed()
        return true
    }
}

final class ContentController: NSViewController {
    // The page runs under the titlebar so content scrolling beneath it blurs through
    // the titlebar material, as in Finder. The page's layout viewport is inset by the
    // same height, so nothing hides at scroll zero.
    let container = NSView()
    var shown: Page?
    private let away = NSStackView()
    private var bringBack: (() -> Void)?
    let banner = NSVisualEffectView()
    let bannerLabel = NSTextField(wrappingLabelWithString: "")
    let findBar = FindBar()
    private let emptyLabel = NSTextField(labelWithString: "No Page Selected")

    var emptyShown: Bool { !emptyLabel.isHidden }

    func showEmpty(_ empty: Bool) {
        emptyLabel.isHidden = !empty || !away.isHidden
    }

    func showBanner(_ text: String?) {
        guard text != (banner.isHidden ? nil : bannerLabel.stringValue) else { return }
        bannerLabel.stringValue = text ?? ""
        bannerLabel.toolTip = text
        banner.isHidden = text == nil
        view.layoutSubtreeIfNeeded()
        inset()
    }

    func showAway(_ action: (() -> Void)?) {
        bringBack = action
        away.isHidden = action == nil
    }

    @objc private func bringBackClicked() { bringBack?() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(container)
        let label = NSTextField(labelWithString: "Open in its own window")
        label.textColor = .secondaryLabelColor
        let button = NSButton(title: "Show Window", target: self, action: #selector(bringBackClicked))
        button.bezelStyle = .push
        away.orientation = .vertical
        away.spacing = 10
        away.addArrangedSubview(label)
        away.addArrangedSubview(button)
        away.isHidden = true
        away.translatesAutoresizingMaskIntoConstraints = false
        banner.material = .headerView
        banner.blendingMode = .withinWindow
        banner.isHidden = true
        banner.translatesAutoresizingMaskIntoConstraints = false
        bannerLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        bannerLabel.maximumNumberOfLines = 3
        bannerLabel.cell?.truncatesLastVisibleLine = true
        bannerLabel.isSelectable = false
        bannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bannerLabel.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        let tint = NSBox()
        tint.boxType = .custom
        tint.borderWidth = 0
        tint.fillColor = .systemOrange.withAlphaComponent(0.16)
        tint.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(tint)
        banner.addSubview(bannerLabel)
        banner.addSubview(line)
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(banner)
        root.addSubview(away)
        root.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            banner.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            banner.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bannerLabel.topAnchor.constraint(equalTo: banner.topAnchor, constant: 7),
            bannerLabel.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -8),
            bannerLabel.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 23),
            bannerLabel.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -21),
            tint.topAnchor.constraint(equalTo: banner.topAnchor),
            tint.bottomAnchor.constraint(equalTo: banner.bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            line.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: banner.bottomAnchor),
            away.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            away.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            container.topAnchor.constraint(equalTo: root.topAnchor),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 480),
        ])
        view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        inset()
    }

    func inset() {
        guard let web = shown?.webView else { return }
        let insets = NSEdgeInsets(top: view.safeAreaInsets.top + (banner.isHidden ? 0 : banner.frame.height), left: 0, bottom: 0, right: 0)
        if web.obscuredContentInsets.top != insets.top { web.obscuredContentInsets = insets }
    }

    func show(page: Page?) {
        guard shown !== page else { return }
        let before = shown
        defer { for changed in [before, page].compactMap({ $0 }) { changed.model.webServer?.meet(on: changed.location) } }
        container.subviews.forEach { $0.removeFromSuperview() }
        shown = page
        findBar.close()
        guard let page else { return }
        let web = page.webView
        web.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: container.topAnchor),
            web.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        inset()
    }
}

class TitleLabel: NSTextField {
    init() {
        super.init(frame: .zero)
        isEditable = false; isBordered = false; drawsBackground = false
        font = .titleBarFont(ofSize: NSFont.systemFontSize)
        lineBreakMode = .byTruncatingTail
        cell?.truncatesLastVisibleLine = true
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyChanged), name: name, object: window)
        }
        var view: NSView? = self
        while let ancestor = view {
            ancestor.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(align), name: NSView.frameDidChangeNotification, object: ancestor)
            view = ancestor.superview
        }
        NotificationCenter.default.addObserver(self, selector: #selector(align), name: NSWindow.didResizeNotification, object: window)
        keyChanged()
        align()
    }
    @objc private func keyChanged() { textColor = window?.isKeyWindow == true ? .labelColor : .secondaryLabelColor }

    var edge: (() -> CGFloat)?
    @objc private func align() {
        guard let edge, window != nil else { return }
        let indent = (edge() - convert(NSPoint.zero, to: nil).x).rounded()
        if indent >= 0, indent != self.indent { self.indent = indent }
    }

    var indent: CGFloat = 0 { didSet { show(stringValue) } }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fit()
    }

    private func fit() {
        let font = font ?? .titleBarFont(ofSize: NSFont.systemFontSize)
        let width = { (text: String) in (text as NSString).size(withAttributes: [.font: font]).width }
        let least = min(width(stringValue), width(String(stringValue.prefix(3)) + "…"))
        alphaValue = bounds.width - indent < least.rounded(.down) ? 0 : 1
    }
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width += indent
        return size
    }
    func show(_ text: String) {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent
        style.lineBreakMode = .byTruncatingTail
        attributedStringValue = NSAttributedString(string: text, attributes: [.font: font ?? .titleBarFont(ofSize: NSFont.systemFontSize), .paragraphStyle: style])
        invalidateIntrinsicContentSize()
        fit()
    }
}
