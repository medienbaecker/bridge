import AppKit

final class Faces: NSView {
    private(set) var people: [WebServer.Present] = []
    private weak var page: Page?
    private static let size: CGFloat = 26
    private static let step: CGFloat = 23

    override var intrinsicContentSize: NSSize {
        NSSize(width: people.isEmpty ? 0 : Self.size + CGFloat(people.count - 1) * Self.step, height: Self.size)
    }

    func show(_ people: [WebServer.Present], on page: Page?) {
        self.page = page
        guard people != self.people else { return }
        self.people = people
        subviews = people.enumerated().map { index, person in
            let face = Face(person, covered: index < people.count - 1 ? Self.step : nil)
            face.frame = NSRect(x: CGFloat(index) * Self.step, y: 0, width: Self.size, height: Self.size)
            face.target = self
            face.action = #selector(visit(_:))
            return face
        }
        invalidateIntrinsicContentSize()
    }

    @objc private func visit(_ sender: Face) {
        page?.call("__bridge.visit(devices)", ["devices": sender.person.devices])
    }
}

final class Face: NSButton {
    let person: WebServer.Present
    private let covered: CGFloat?
    static let colours = [0xae3ec9, 0xe8590c, 0x2f9e44, 0x0c8599, 0xd6336c, 0xa16207]

    init(_ person: WebServer.Present, covered: CGFloat?) {
        self.person = person
        self.covered = covered
        super.init(frame: .zero)
        isBordered = false
        title = ""
        toolTip = person.name
        setAccessibilityLabel("Go to \(person.name)")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if let covered {
            let visible = NSBezierPath(rect: bounds)
            visible.append(NSBezierPath(ovalIn: bounds.offsetBy(dx: covered, dy: 0).insetBy(dx: -2, dy: -2)))
            visible.windingRule = .evenOdd
            visible.addClip()
        }
        let colour = Self.colours[person.colour % Self.colours.count]
        NSColor(srgbRed: CGFloat(colour >> 16) / 255, green: CGFloat(colour >> 8 & 0xff) / 255, blue: CGFloat(colour & 0xff) / 255, alpha: 1).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let initial = NSAttributedString(string: person.name.prefix(1).uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
        let size = initial.size()
        initial.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}
