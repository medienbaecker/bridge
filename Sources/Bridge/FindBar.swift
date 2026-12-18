import AppKit
import WebKit

final class FindBar: NSView, NSSearchFieldDelegate {
    let field = NSSearchField()
    private let steps = NSSegmentedControl(images: [NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous")!, NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next")!], trackingMode: .momentary, target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    let status = NSTextField(labelWithString: "")
    private weak var web: WKWebView?
    var onShown: (Bool) -> Void = { _ in }
    private(set) var shown = false
    var found: Bool?

    var canStep: Bool { shown && !field.stringValue.isEmpty }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 44))
        field.placeholderString = "Find in Page"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(typed)
        field.controlSize = .large
        steps.target = self
        steps.action = #selector(stepped)
        steps.segmentStyle = .separated
        steps.controlSize = .large
        done.target = self
        done.action = #selector(closeClicked)
        done.controlSize = .large
        status.textColor = .secondaryLabelColor
        for view in [field, steps, done, status] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.widthAnchor.constraint(equalToConstant: 260),
            steps.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 8),
            steps.centerYAnchor.constraint(equalTo: centerYAnchor),
            status.leadingAnchor.constraint(equalTo: steps.trailingAnchor, constant: 12),
            status.centerYAnchor.constraint(equalTo: centerYAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: done.leadingAnchor, constant: -12),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            done.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func open(in web: WKWebView, text: String? = nil) {
        self.web = web
        if let text { field.stringValue = text }
        shown = true
        onShown(true)
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        if !field.stringValue.isEmpty { find(backwards: false, fresh: true) }
    }

    func useSelection(in web: WKWebView) {
        Task { @MainActor in
            guard let text = try? await web.evaluateJavaScript("getSelection().toString()", in: nil, contentWorld: Page.world) as? String, !text.isEmpty else { return }
            let board = NSPasteboard(name: .find)
            board.clearContents()
            board.setString(text, forType: .string)
            open(in: web, text: text)
        }
    }

    func close() {
        guard shown else { return }
        shown = false
        onShown(false)
        found = nil
        status.stringValue = ""
        clear()
        if let web { window?.makeFirstResponder(web) }
    }

    func step(backwards: Bool) { find(backwards: backwards) }

    static let script = """
    (query, step, fresh) => {
      const state = window.__bridgeFind ??= { query: "", ranges: [], index: -1 };
      if (!window.__bridgeFindSheet) {
        window.__bridgeFindSheet = new CSSStyleSheet();
        window.__bridgeFindSheet.replaceSync("::highlight(bridge-find) { background-color: rgb(255 214 10 / 0.35); } ::highlight(bridge-find-current) { background-color: rgb(255 214 10); color: black; }");
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, window.__bridgeFindSheet];
      }
      if (fresh || state.query !== query) {
        state.query = query; state.ranges = []; state.index = -1;
        const needle = query.toLocaleLowerCase();
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, { acceptNode: node => {
          const element = node.parentElement;
          if (!element || element.closest("script, style, noscript, template")) return NodeFilter.FILTER_REJECT;
          return element.checkVisibility() ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
        } });
        while (needle && walker.nextNode()) {
          const text = walker.currentNode.data.toLocaleLowerCase();
          for (let at = text.indexOf(needle); at !== -1; at = text.indexOf(needle, at + needle.length)) {
            const range = new Range();
            range.setStart(walker.currentNode, at);
            range.setEnd(walker.currentNode, at + needle.length);
            state.ranges.push(range);
          }
        }
      }
      const count = state.ranges.length;
      state.index = count ? (state.index + step + count) % count : -1;
      CSS.highlights.set("bridge-find", new Highlight(...state.ranges));
      if (count) {
        const current = state.ranges[state.index];
        CSS.highlights.set("bridge-find-current", new Highlight(current));
        const box = current.getBoundingClientRect();
        if (box.top < 60 || box.bottom > innerHeight - 20) current.startContainer.parentElement.scrollIntoView({ block: "center" });
      } else {
        CSS.highlights.delete("bridge-find-current");
      }
      return [state.index + 1, count];
    }
    """

    private func find(backwards: Bool, fresh: Bool = false) {
        guard let web else { return }
        let query = field.stringValue
        let call = "return (\(Self.script))(query, step, fresh)"
        web.callAsyncJavaScript(call, arguments: ["query": query, "step": fresh ? 1 : (backwards ? -1 : 1), "fresh": fresh], in: nil, in: .page) { [weak self] result in
            guard let self, let pair = (try? result.get()) as? [Int], pair.count == 2 else { return }
            found = query.isEmpty ? nil : pair[1] > 0
            status.stringValue = query.isEmpty ? "" : pair[1] == 0 ? "Not found" : "\(pair[0]) of \(pair[1])"
        }
    }

    private func clear() {
        web?.evaluateJavaScript("CSS.highlights.delete('bridge-find'); CSS.highlights.delete('bridge-find-current'); window.__bridgeFind = undefined")
    }

    @objc private func typed() { find(backwards: false, fresh: true) }

    @objc private func stepped() { find(backwards: steps.selectedSegment == 0) }

    @objc private func closeClicked() { close() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            find(backwards: NSApp.currentEvent?.modifierFlags.contains(.shift) == true); return true
        case #selector(NSResponder.cancelOperation(_:)):
            close(); return true
        default: return false
        }
    }
}

extension NSLayoutConstraint {
    func withPriority(_ priority: NSLayoutConstraint.Priority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
