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
    async (query, step, fresh) => {
      const state = window.__bridgeFind ??= { index: -1, undo: [] };
      const turn = state.turn = Symbol();
      if (!window.__bridgeFindSheet) {
        window.__bridgeFindSheet = new CSSStyleSheet();
        window.__bridgeFindSheet.replaceSync("::highlight(bridge-find) { background-color: rgb(255 214 10 / 0.35); } ::highlight(bridge-find-current) { background-color: rgb(255 214 10); color: black; } [data-bridge-find='clamp'] { display: block !important; } [data-bridge-find='ellipsis'] { text-overflow: clip !important; white-space: normal !important; }");
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, window.__bridgeFindSheet];
      }
      const reach = node => {
        if (node.nodeType === Node.TEXT_NODE) return getComputedStyle(node.parentElement).visibility === "visible" ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
        const style = getComputedStyle(node);
        const unreachable = node.matches("script, style, noscript, template, select, textarea, canvas, video, audio, iframe, object")
          || style.display === "none"
          || (style.contentVisibility === "hidden" && node.hidden !== "until-found")
          || (style.width === "1px" && style.overflowX !== "visible");
        return unreachable ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP;
      };
      const scan = () => {
        const ranges = [];
        const needle = query.toLocaleLowerCase();
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, reach);
        while (needle && walker.nextNode()) {
          const text = walker.currentNode.data.toLocaleLowerCase();
          for (let at = text.indexOf(needle); at !== -1; at = text.indexOf(needle, at + needle.length)) {
            const range = new Range();
            range.setStart(walker.currentNode, at);
            range.setEnd(walker.currentNode, at + needle.length);
            ranges.push(range);
          }
        }
        return ranges;
      };
      const reveal = async range => {
        const node = range.startContainer;
        let told = false;
        for (let child = node, box = node.parentElement; box; child = box, box = box.parentElement) {
          if (box.hidden === "until-found") {
            told = true;
            box.dispatchEvent(new Event("beforematch", { bubbles: true }));
            box.hidden = false;
          }
          if (box.matches("details:not([open])") && child !== box.querySelector(":scope > summary")) box.open = true;
        }
        if (told) await new Promise(done => setTimeout(done));
      };
      const uncut = node => {
        for (let box = node.parentElement; box; box = box.parentElement) {
          const style = getComputedStyle(box);
          const clamp = style.display.startsWith("-webkit-") && style.webkitBoxOrient === "vertical";
          const ellipsis = style.textOverflow === "ellipsis" && box.scrollWidth > box.clientWidth;
          if (!clamp && !ellipsis) continue;
          box.setAttribute("data-bridge-find", clamp ? "clamp" : "ellipsis");
          state.undo.push(() => box.removeAttribute("data-bridge-find"));
        }
      };
      const bring = range => {
        for (let box = range.startContainer.parentElement; box; box = box.parentElement) {
          const word = range.getBoundingClientRect();
          const frame = box === document.scrollingElement ? new DOMRect(0, 60, innerWidth, innerHeight - 80) : box.getBoundingClientRect();
          const top = word.top < frame.top || word.bottom > frame.bottom ? (word.top + word.bottom - frame.top - frame.bottom) / 2 : 0;
          const left = word.left < frame.left || word.right > frame.right ? (word.left + word.right - frame.left - frame.right) / 2 : 0;
          const style = getComputedStyle(box);
          if (top || left) {
            const from = { top: box.scrollTop, left: box.scrollLeft, behavior: "instant" };
            if (style.overflowX === "hidden" || style.overflowY === "hidden") state.undo.push(() => box.scrollTo(from));
            box.scrollBy({ top, left, behavior: "instant" });
          }
          if (style.position === "fixed") break;
        }
      };
      const visible = range => range.startContainer.parentElement.checkVisibility();
      state.undo.splice(0).forEach(undo => undo());
      let ranges = scan();
      if (fresh || state.index < 0) state.index = Math.max(0, ranges.findIndex(visible));
      else state.index = (state.index + step + ranges.length) % ranges.length;
      for (let tries = 0; tries < 2 && ranges.length && !visible(ranges[state.index]); tries++) {
        const { startContainer, startOffset } = ranges[state.index];
        await reveal(ranges[state.index]);
        if (window.__bridgeFind?.turn !== turn) return null;
        ranges = scan();
        const same = ranges.findIndex(range => range.startContainer === startContainer && range.startOffset === startOffset);
        state.index = same < 0 ? Math.min(state.index, ranges.length - 1) : same;
      }
      CSS.highlights.set("bridge-find", new Highlight(...ranges));
      if (ranges.length) {
        const current = ranges[state.index];
        CSS.highlights.set("bridge-find-current", new Highlight(current));
        uncut(current.startContainer);
        bring(current);
      } else {
        state.index = -1;
        CSS.highlights.delete("bridge-find-current");
      }
      return [state.index + 1, ranges.length];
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
        web?.evaluateJavaScript("CSS.highlights.delete('bridge-find'); CSS.highlights.delete('bridge-find-current'); window.__bridgeFind?.undo.forEach(undo => undo()); window.__bridgeFind = undefined")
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
