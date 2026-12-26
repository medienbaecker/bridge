import SwiftUI
import WebKit

struct PageView: View {
    let url: URL
    let server: URL
    let title: String
    @State private var page: Page
    @Environment(\.dismiss) private var dismiss

    init(url: URL, server: URL, title: String) {
        self.url = url
        self.server = server
        self.title = title
        _page = State(initialValue: Page(url: url, server: server))
    }

    var body: some View {
        Web(view: page.view)
            .ignoresSafeArea(edges: .bottom)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { page.floor = $0 }
            .overlay { failure }
            .safeAreaInset(edge: .top, spacing: 0) { banner }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
            .sheet(item: $page.draft) { draft in Note(draft: draft, page: page) }
            .sensoryFeedback(.impact(weight: .light), trigger: page.draft?.id) { _, id in id?.hasPrefix("new-") == true }
            .sensoryFeedback(.success, trigger: page.sent) { _, sent in sent }
            .onAppear { page.leave = { dismiss() } }
    }

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        if !page.here.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: -3) {
                    ForEach(page.here) { person in
                        Button { page.visit(person) } label: {
                            Text(person.initial)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background {
                                    Circle()
                                        .fill(LinearGradient(colors: [person.colour.mix(with: .white, by: 0.16), person.colour], startPoint: .top, endPoint: .bottom))
                                        .padding(2)
                                        .background(.white, in: .circle)
                                        .compositingGroup()
                                        .shadow(color: .black.opacity(0.14), radius: 1, y: 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Go to \(person.name)")
                    }
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItem(placement: .bottomBar) {
            Button("Pin Notes", systemImage: page.pinning ? "pin.fill" : "pin", action: pin)
                .tint(page.pinning ? Color.accentColor : Color.primary)
                .disabled(!page.live)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button(action: send) {
                Image(systemName: page.sent ? "clock" : "paperplane")
                    .overlay(alignment: .topTrailing) { count }
            }
            .accessibilityLabel(page.sent ? "Sent" : "Send")
            .accessibilityValue(page.notes > 0 && !page.sent ? "\(page.notes) notes" : "")
            .disabled(!page.live)
        }
    }

    @ViewBuilder private var count: some View {
        if page.notes > 0 && !page.sent {
            Text(page.notes, format: .number)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(.red, in: .capsule)
                .fixedSize()
                .offset(x: 12, y: -10)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private func pin() {
        page.call("__bridge.pinning(\(!page.pinning))")
    }

    private func send() {
        page.call("document.dispatchEvent(new Event('bridge:send'))")
    }

    @ViewBuilder private var failure: some View {
        switch page.reach {
        case .asleep: ContentUnavailableView("The Mac is asleep", systemImage: "moon", description: Text("The page comes back when it wakes.")).background(.background)
        case .closed: ContentUnavailableView("Bridge isn’t open on the Mac", systemImage: "moon", description: Text("The page comes back when it opens.")).background(.background)
        case .gone: ContentUnavailableView("This page's file is gone", systemImage: "doc").background(.background)
        case .ready: EmptyView()
        }
    }

    @ViewBuilder private var banner: some View {
        if !page.banner.isEmpty {
            Text(page.banner)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .transition(.opacity)
        }
    }
}

private struct Web: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

@Observable final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    enum Reach { case ready, asleep, closed, gone }

    struct Person: Equatable, Identifiable {
        let name: String
        let initial: String
        let colour: Color
        let devices: [String]
        var id: [String] { devices }

        init?(_ body: [String: Any]) {
            guard let name = body["name"] as? String, let initial = body["initial"] as? String, let devices = body["devices"] as? [String],
                  let hex = body["colour"] as? String, let colour = Int(hex.dropFirst(), radix: 16) else { return nil }
            self.name = name
            self.initial = initial
            self.devices = devices
            self.colour = Color(red: Double(colour >> 16) / 255, green: Double(colour >> 8 & 0xff) / 255, blue: Double(colour & 0xff) / 255)
        }
    }

    struct Draft: Equatable, Identifiable {
        let id: String
        let text: String
        let saved: Bool
        let lost: Bool
        let top: CGFloat
        let bottom: CGFloat
    }

    let view: WKWebView
    let server: URL
    let address: URL
    var pinning = false
    var sent = false
    var readOnly = false
    var live = false
    var notes = 0
    var banner = ""
    var here: [Person] = []
    var reach = Reach.ready
    var draft: Draft?
    @ObservationIgnored var leave: () -> Void = {}
    @ObservationIgnored var floor: CGFloat = 0 { didSet { inset() } }
    @ObservationIgnored private var lifted: CGFloat = 0 { didSet { inset() } }
    @ObservationIgnored private var retry: Task<Void, Never>?

    init(url: URL, server: URL) {
        self.server = server
        address = url
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(Relay(self), name: "phone")
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = true
        view.scrollView.keyboardDismissMode = .interactive
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isOpaque = false
        view.backgroundColor = .systemBackground
        view.load(URLRequest(url: url))
    }

    func call(_ script: String) {
        view.evaluateJavaScript(script, completionHandler: nil)
    }

    func visit(_ person: Person) {
        view.callAsyncJavaScript("__bridge.visit(devices)", arguments: ["devices": person.devices], in: nil, in: .page)
    }

    func finish(_ id: String, _ action: String, _ text: String) {
        let arguments = [id, action, text].map { (try? String(data: JSONEncoder().encode($0), encoding: .utf8)) ?? "\"\"" }
        call("__bridge.finish(\(arguments.joined(separator: ", ")))")
        lower()
    }

    private func inset() {
        let bottom = max(floor, lifted)
        view.scrollView.contentInset.bottom = bottom
        view.scrollView.verticalScrollIndicatorInsets.bottom = floor
    }

    func reveal(above edge: CGFloat) {
        guard let draft, edge > 0 else { return }
        let scroll = view.scrollView
        let origin = view.convert(CGPoint.zero, to: nil).y
        let covered = origin + draft.bottom + 16 - edge
        guard covered > 0 else { return }
        lifted = max(lifted, view.bounds.height + origin - edge)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: scroll.contentOffset.y + covered), animated: true)
        self.draft = Draft(id: draft.id, text: draft.text, saved: draft.saved, lost: draft.lost, top: draft.top - covered, bottom: draft.bottom - covered)
    }

    private func lower() {
        guard lifted > 0 else { return }
        lifted = 0
        let scroll = view.scrollView
        let end = max(scroll.contentSize.height + scroll.contentInset.bottom - scroll.bounds.height, 0)
        if scroll.contentOffset.y > end { scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: end), animated: true) }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        switch body["type"] as? String {
        case "state":
            pinning = body["pinning"] as? Bool ?? false
            sent = body["sent"] as? Bool ?? false
            readOnly = body["readOnly"] as? Bool ?? false
            live = !readOnly
            notes = body["notes"] as? Int ?? 0
            withAnimation {
                banner = body["banner"] as? String ?? ""
                here = (body["here"] as? [[String: Any]] ?? []).compactMap(Person.init)
            }
        case "compose":
            draft = Draft(id: body["id"] as? String ?? "", text: body["text"] as? String ?? "", saved: body["saved"] as? Bool ?? false,
                          lost: body["lost"] as? Bool ?? false, top: body["top"] as? CGFloat ?? 0, bottom: body["bottom"] as? CGFloat ?? 0)
        default: break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return .allow }
        if url.host == server.host && url.port == server.port {
            if url.path == "/" { leave(); return .cancel }
            return .allow
        }
        if action.navigationType == .linkActivated {
            await UIApplication.shared.open(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame, let status = (response.response as? HTTPURLResponse)?.statusCode else { return .allow }
        if (502...504).contains(status) { fail(.closed); return .cancel }
        if status == 404 { reach = .gone }
        return .allow
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.host == server.host && url.port == server.port { webView.load(action.request) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        live = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if reach != .gone { reach = .ready }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if (error as? URLError)?.code != .cancelled && (error as NSError).code != NSURLErrorCancelled && (error as NSError).code != 102 { fail(.asleep) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    private func fail(_ reason: Reach) {
        reach = reason
        live = false
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, !Task.isCancelled else { return }
            view.load(URLRequest(url: view.url ?? address))
        }
    }
}

private final class Relay: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

private struct Note: View {
    let draft: Page.Draft
    let page: Page
    @State private var text = ""
    @State private var done = false
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What about this?", text: $text, axis: .vertical)
                        .lineLimit(2...4)
                        .focused($typing)
                } footer: {
                    if draft.lost { Text("Pointing at nothing now") }
                }
                if draft.saved {
                    Section { Button("Delete Note", role: .destructive) { finish("delete") } }
                }
            }
            .navigationTitle(draft.saved ? "Note" : "New Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { finish("cancel") } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { finish("save") }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.height(draft.saved ? 280 : 200)])
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { page.reveal(above: $0) }
        .onAppear {
            text = draft.text
            typing = true
        }
        .onDisappear { if !done { page.finish(draft.id, "close", text) } }
    }

    private func finish(_ action: String) {
        done = true
        page.finish(draft.id, action, text)
        page.draft = nil
    }
}
