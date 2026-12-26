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
            let face = Face(person)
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
    static let colours = [
        0xe14754, 0x00a655, 0x9167ea, 0xc96c00, 0x00a0c4, 0xd34a9b, 0x6c9700, 0x447ff7,
        0x8b2100, 0x00654c, 0x6b2b84, 0x6a4600, 0x00578e, 0x8b183e, 0x006003, 0x453b9b,
        0xa45900, 0x008489, 0x9b4e8c, 0x707500, 0x2772b7, 0xad4c43, 0x00855c, 0x7e59ac
    ]

    init(_ person: WebServer.Present) {
        self.person = person
        super.init(frame: .zero)
        isBordered = false
        title = ""
        toolTip = person.name
        setAccessibilityLabel("Go to \(person.name)")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let hex = Self.colours[person.colour % Self.colours.count]
        let colour = NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.14)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        NSGraphicsContext.restoreGraphicsState()
        let rim = bounds.width / 14
        NSGradient(starting: colour, ending: colour.blended(withFraction: 0.16, of: .white)!)!.draw(in: NSBezierPath(ovalIn: bounds.insetBy(dx: rim, dy: rim)), angle: -90)
        let initial = NSAttributedString(string: person.name.prefix(1).uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
        let size = initial.size()
        initial.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}
