import AppKit
import WebKit

final class FindBar: NSVisualEffectView, NSSearchFieldDelegate {
    let field = NSSearchField()
    private let steps = NSSegmentedControl(images: [NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous")!, NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next")!], trackingMode: .momentary, target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    let status = NSTextField(labelWithString: "")
    private lazy var collapsed = heightAnchor.constraint(equalToConstant: 0)
    private weak var web: WKWebView?
    var onChange: () -> Void = {}
    var found: Bool?

    var canStep: Bool { !isHidden && !field.stringValue.isEmpty }

    init() {
        super.init(frame: .zero)
        material = .headerView
        blendingMode = .withinWindow
        isHidden = true
        clipsToBounds = true
        field.placeholderString = "Find in Page"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(typed)
        steps.target = self
        steps.action = #selector(stepped)
        steps.segmentStyle = .separated
        done.target = self
        done.action = #selector(closeClicked)
        done.bezelStyle = .push
        done.controlSize = .small
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let line = NSBox()
        line.boxType = .separator
        for view in [field, steps, done, status, line] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            field.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            field.widthAnchor.constraint(equalToConstant: 240),
            steps.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 8),
            steps.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: steps.trailingAnchor, constant: 10),
            status.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            done.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 38).withPriority(.defaultHigh),
        ])
        collapsed.isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func open(in web: WKWebView, text: String? = nil) {
        self.web = web
        if let text { field.stringValue = text }
        isHidden = false
        collapsed.isActive = false
        onChange()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        if !field.stringValue.isEmpty { find(backwards: false, fresh: true) }
    }

    func close() {
        guard !isHidden else { return }
        isHidden = true
        collapsed.isActive = true
        found = nil
        status.stringValue = ""
        clear()
        if let web { window?.makeFirstResponder(web) }
        onChange()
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
