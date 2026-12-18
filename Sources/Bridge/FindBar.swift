import AppKit
import WebKit

final class FindBar: NSVisualEffectView, NSSearchFieldDelegate {
    let field = NSSearchField()
    private let steps = NSSegmentedControl(images: [NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous")!, NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next")!], trackingMode: .momentary, target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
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
        if !field.stringValue.isEmpty { find(backwards: false) }
    }

    func close() {
        guard !isHidden else { return }
        isHidden = true
        collapsed.isActive = true
        found = nil
        status.stringValue = ""
        web?.evaluateJavaScript("getSelection().removeAllRanges()")
        if let web { window?.makeFirstResponder(web) }
        onChange()
    }

    func step(backwards: Bool) { find(backwards: backwards) }

    private func find(backwards: Bool) {
        guard let web, !field.stringValue.isEmpty else { status.stringValue = ""; found = nil; return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        web.find(field.stringValue, configuration: configuration) { [weak self] result in
            self?.found = result.matchFound
            self?.status.stringValue = result.matchFound ? "" : "Not found"
        }
    }

    @objc private func typed() {
        web?.evaluateJavaScript("getSelection().removeAllRanges()")
        find(backwards: false)
    }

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
