import Testing
import Foundation
@testable import BridgeCore

@Test func jsonValueRoundTrip() throws {
    let v: JSONValue = .object(["a": .number(1), "b": .array([.string("x"), .bool(true), .null])])
    let data = try JSON.compact.encode(v)
    #expect(try JSON.decoder.decode(JSONValue.self, from: data) == v)
    #expect(JSONValue(any: NSNumber(value: true)) == .bool(true))
    #expect(JSONValue(any: NSNumber(value: 1)) == .number(1))
}

@Test func nonFiniteNumbersAreScrubbed() throws {
    let data = try JSON.compact.encode(JSONValue.number(.nan))
    #expect(String(decoding: data, as: UTF8.self) == "0")
}

@Test func mailDraftsAreTheirOwnKind() {
    #expect(Kind.of("/a/reply.mail.md") == .mail)
    #expect(Kind.of("/a/Reply.MAIL.MD") == .mail)
    #expect(Kind.of("/a/notes.md") == .md)
    #expect(BridgeEntry.defaultTitle("/a/reply.mail.md") == "reply")
    #expect(Lint(kitCSS: "").run(file: "/a/reply.mail.md", text: "Hallo,\n\n> lorem").isEmpty)
}

@Test func diffsAreTheirOwnKind() {
    #expect(Kind.of("/a/change.diff") == .diff)
    #expect(Kind.of("/a/0001-Fix.PATCH") == .diff)
    #expect(Lint(kitCSS: "").run(file: "/a/change.diff", text: "-<div class=\"lorem\">\n+<div>").isEmpty)
}

@Test func sidecarPaths() {
    // A record lives in the store, named after its page and keyed by the page's resolved path; a site's by its URL.
    let page = Paths.sidecar(for: "/tmp/x/page.jsx").path
    #expect(page.contains("/answers/page.jsx-") && page.hasSuffix(".bridge.json") && page.split(separator: "-").last!.count == 12 + ".bridge.json".count)
    #expect(Paths.sidecar(for: "https://example.test/a").path.hasSuffix("/answers/" + Paths.id(for: "https://example.test/a") + ".bridge.json"))
    #expect(Paths.legacySidecar(for: "/tmp/x/page.jsx").path == "/tmp/x/page.jsx.bridge.json")
    #expect(Paths.dataFile(for: "/tmp/x/page.jsx").path == "/tmp/x/page.data.json")
}

@Test func listingOrdersProjectsByActivity() {
    var l = Listing()
    l.bridges.append(BridgeEntry(location: "/a/one.html", project: "/a", session: "s", at: Date(timeIntervalSince1970: 100)))
    l.bridges.append(BridgeEntry(location: "/b/two.html", project: "/b", session: "s", at: Date(timeIntervalSince1970: 200)))
    l.bridges.append(BridgeEntry(location: "/a/three.html", project: "/a", session: "s", at: Date(timeIntervalSince1970: 300)))
    #expect(l.projects == ["/a", "/b"])
    #expect(l.bridges(in: "/a", crossed: false).map(\.title) == ["three", "one"])
}

@Test func requestRoundTrip() throws {
    let r = Request.present(locations: ["/x.html"], cwd: "/x", session: "tty", ground: Ground(repo: "/x", branch: "main", commit: "abc"), links: "window", site: "http://example.test")
    let data = try JSON.compact.encode(r)
    let back = try JSON.decoder.decode(Request.self, from: data)
    if case .present(let l, _, _, let g, let links, let site) = back { #expect(l == ["/x.html"]); #expect(g?.commit == "abc"); #expect(links == "window"); #expect(site == "http://example.test") } else { Issue.record("wrong case") }
    let older = Data(#"{"present":{"locations":["/x.html"],"cwd":"/x","session":"tty"}}"#.utf8)
    if case .present(_, _, _, _, let links, _) = try JSON.decoder.decode(Request.self, from: older) { #expect(links == nil) } else { Issue.record("wrong case") }
}

@Test func responseRoundTrip() throws {
    let r = Response.ok(.number(2))
    let data = try JSON.compact.encode(r)
    let s = String(decoding: data, as: UTF8.self)
    let back = try JSON.decoder.decode(Response.self, from: data)
    #expect(back.value == .number(2), "wire: \(s)")
    #expect(JSONValue(any: 2 as Any) == .number(2))
    #expect(JSONValue(any: "x" as Any) == .string("x"))
    #expect(JSONValue(any: true as Any) == .bool(true))
    let opt: Any? = 3
    #expect(JSONValue(any: opt ?? NSNull()) == .number(3))
}

@Test func sidecarFromAnEarlierBuildDecodesWithDefaults() throws {
    let old = #"{"answers":{"script":"Der alte Text"},"status":"sent"}"#
    let s = try JSON.decoder.decode(Sidecar.self, from: Data(old.utf8))
    #expect(s.answers["script"] == .string("Der alte Text"))
    #expect(s.status == "sent")
    #expect(s.version == 1)
    #expect(s.comments.isEmpty && s.history.isEmpty && s.fingerprint == nil)
}

@Test func sidecarKeepsFieldsItDoesNotKnow() throws {
    let json = #"{"status":"open","version":2,"future":{"kept":true},"mood":"blue"}"#
    var s = try JSON.decoder.decode(Sidecar.self, from: Data(json.utf8))
    #expect(s.extra["future"] == .object(["kept": .bool(true)]))
    s.answers["a"] = .string("b")
    let again = try JSON.decoder.decode(Sidecar.self, from: s.data())
    #expect(again.extra["mood"] == .string("blue"))
    #expect(again.version == 2 && again.answers["a"] == .string("b"))
}

@Test func unreadableSidecarIsRefusedNotReplaced() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("broken-\(UUID().uuidString).bridge.json")
    let bytes = Data(#"{"status":"open","version":1,"answers":{"a":"Lost"#.utf8)
    try bytes.write(to: url)
    #expect(throws: Sidecar.Unreadable.self) { try Sidecar.load(url) }
    #expect(throws: Sidecar.Unreadable.self) { try Sidecar.modify(url) { $0.status = "sent" } }
    #expect(try Data(contentsOf: url) == bytes)
    let wrongShape = Data(#"{"version":"one"}"#.utf8)
    try wrongShape.write(to: url)
    #expect(throws: Sidecar.Unreadable.self) { try Sidecar.load(url) }
    #expect(try Sidecar.load(url.appendingPathExtension("missing")).version == 1)
}

@Test func datesKeepFractionsAndStillReadWholeSeconds() throws {
    let stamp = Date(timeIntervalSince1970: 1_790_000_000.25)
    let written = String(decoding: try JSON.compact.encode(["at": stamp]), as: UTF8.self)
    #expect(written.contains(".250Z"))
    let back = try JSON.decoder.decode([String: Date].self, from: Data(written.utf8))
    #expect(abs(back["at"]!.timeIntervalSince(stamp)) < 0.001)
    let old = try JSON.decoder.decode([String: Date].self, from: Data(#"{"at":"2026-09-20T20:00:00Z"}"#.utf8))
    #expect(old["at"] == Date(timeIntervalSince1970: 1_789_934_400))
    let same = String(decoding: try JSON.compact.encode(old), as: UTF8.self)
    #expect(same == #"{"at":"2026-09-20T20:00:00Z"}"#)
}

@Test func oneRecordForEverySpellingOfAPath() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spell-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let real = dir.appendingPathComponent("page.html"); try Data("x".utf8).write(to: real)
    let link = dir.appendingPathComponent("link"); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir)
    let a = Paths.sidecar(for: real.path)
    let b = Paths.sidecar(for: link.appendingPathComponent("page.html").path)
    let c = Paths.sidecar(for: dir.appendingPathComponent("sub/../page.html").path)
    #expect(a == b && b == c)
}

@Test func aGonePageResolvesLikeOneThatExists() {
    let gone = "spell-\(UUID().uuidString)/page.md"
    #expect(Paths.resolve("/private/tmp/" + gone, relativeTo: "/") == "/tmp/" + gone)
    #expect(Paths.resolve("/tmp/" + gone, relativeTo: "/") == "/tmp/" + gone)
}

@Test func lintNamesTheFourFaults() {
    let kit = ".muted { color: red } .card { border: 0 } .row { display: flex } .row.between { } .num { } .draft { padding: 14px } .bar::after { } .token.comment { } .bridge-pin { }"
    let page = """
    <title>Editor notes</title>
    <style>.th { border-radius: 3px; color: #333 } .th.draft { border: 1px dashed red }</style>
    <div class="card faint">x</div>
    <figure class="th draft"></figure>
    <pre><code class="language-html">#item-a     "Lorem ipsum"       fallback A
    #item-b     "Dolor sit"         B</code></pre>
    <pre><code class="language-php">&lt;?php return $page->children();</code></pre>
    """
    let findings = Lint(kitCSS: kit).run(html: page)
    let texts = findings.map(\.text)
    #expect(texts.contains { $0.hasPrefix("`.faint` styles nothing: did you mean `.muted`?") })
    #expect(texts.contains { $0.hasPrefix("`.draft` is styled by this page and by the kit") && $0.contains("`.editor-draft`") })
    #expect(texts.contains { $0.hasPrefix("colours of your own and no dark variant") })
    #expect(!texts.contains { $0.contains("radius") })
    #expect(texts.filter { $0.contains("columns spaced by hand") }.count == 1)
    #expect(!texts.contains { $0.contains("`.card`") })
    #expect(findings.filter { $0.level == .error }.count == 2)
    #expect(Lint(kitCSS: kit).vocabulary == ["muted", "card", "row", "between", "num", "draft", "bar"])
}

@Test func theUsersAnswersAreKeptApartFromThePagesProposals() throws {
    // A record as builds before defaults wrote it comes out byte-identical.
    let earlier = #"{"answers":{"layout":"grid","radius":8},"comments":[],"history":[],"questions":["layout","radius"],"status":"open","version":1}"#
    let s = try JSON.decoder.decode(Sidecar.self, from: Data(earlier.utf8))
    #expect(s.defaults.isEmpty && s.answers["layout"] == .string("grid"))
    #expect(String(decoding: try JSON.compact.encode(s), as: UTF8.self) == earlier)
    // A record that listed defaults among the answers moves them to the page's proposals.
    let listed = #"{"answers":{"layout":"grid","radius":8},"defaults":["radius"],"questions":["layout","radius"],"status":"open","version":1}"#
    let m = try JSON.decoder.decode(Sidecar.self, from: Data(listed.utf8))
    #expect(m.answers == ["layout": .string("grid")])
    #expect(m.defaults == ["radius": .number(8)])
    // Proposals, the answers at Send and what was withdrawn survive a round trip.
    var d = m; d.answers = [:]; d.sentAnswers = ["layout": .string("grid")]; d.withdrawn = ["layout"]
    let back = try JSON.decoder.decode(Sidecar.self, from: try JSON.compact.encode(d))
    #expect(back.proposed == ["radius": .number(8)] && back.sentAnswers == ["layout": .string("grid")] && back.withdrawn == ["layout"])
}

@Test func scratchpadNamesTheProjectItCameFrom() throws {
    // The project is encoded in the scratchpad path with every separator turned into
    // a dash, which a dash in a directory name looks exactly like, so the decode is
    // checked against real directories.
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bridge-scratchpad-\(UUID().uuidString)")
    let projects = root.appendingPathComponent("Work/Projects")
    for name in ["Project-A", "test-alter", "test", "site"] {
        try fm.createDirectory(at: projects.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    // The real path of the temp root, because the decode walks the filesystem.
    let base = projects.resolvingSymlinksInPath().path
    func cwd(_ dir: String) -> String {
        "/tmp/claude-501/" + dir.replacingOccurrences(of: "/", with: "-") + "/" + UUID().uuidString + "/scratchpad"
    }

    // A plain name, a name with a dash in it, and one whose sibling is a prefix of it.
    #expect(Ground.claudeScratchpadProject(cwd(base + "/site")) == base + "/site")
    #expect(Ground.claudeScratchpadProject(cwd(base + "/Project-A")) == base + "/Project-A")
    #expect(Ground.claudeScratchpadProject(cwd(base + "/test-alter")) == base + "/test-alter")
    // A project whose folder is gone is still named correctly.
    #expect(Ground.claudeScratchpadProject(cwd(base + "/old-project")) == base + "/old-project")
    // A folder inside the scratchpad is still that session's project.
    #expect(Ground.claudeScratchpadProject(cwd(base + "/site") + "/notes") == base + "/site")
    // Not a scratchpad at all, and a scratchpad whose segment encodes no path.
    #expect(Ground.claudeScratchpadProject("/Users/x/Work/thing") == nil)
    #expect(Ground.claudeScratchpadProject("/tmp/claude-501/bash-edit-diff/x/scratchpad") == nil)
    // The whole point: a session in its own scratchpad never reports `scratchpad`.
    #expect(Ground.projectRoot(for: cwd(base + "/site")) == base + "/site")
    try? fm.removeItem(at: root)
}

@Test func lintLetsAPageChooseColoursThatHaveADarkVariant() {
    let palette = ".lane { background: oklch(0.62 0.17 145); border-radius: 4px }"
    let lone = "<style>\(palette)</style><div class=\"lane\"></div>"
    let paired = "<style>\(palette) @media (prefers-color-scheme: dark) { .lane { background: oklch(0.7 0.16 145) } }</style><div class=\"lane\"></div>"
    #expect(Lint(kitCSS: "").run(html: lone).map(\.text).filter { $0.hasPrefix("colours of your own and no dark variant") }.count == 1)
    #expect(Lint(kitCSS: "").run(html: paired).isEmpty)
    let inline = paired + "<span style=\"background: #c33\"></span><span style=\"width: 30%\"></span>"
    #expect(Lint(kitCSS: "").run(html: inline).map(\.text) == ["a colour in a style attribute (#c33): no dark variant can reach it; set a custom property from your <style> instead"])
}

@Test func lintNamesABlobWorklet() {
    let blob = "<script>const u = URL.createObjectURL(new Blob([src])); await ctx.audioWorklet.addModule(u);</script>"
    let file = "<script>await ctx.audioWorklet.addModule('synth.js');</script>"
    #expect(Lint(kitCSS: "").run(html: blob).contains { $0.text.hasPrefix("an AudioWorklet module from a blob URL") })
    #expect(!Lint(kitCSS: "").run(html: file).contains { $0.text.hasPrefix("an AudioWorklet module from a blob URL") })
}

@Test func lintNamesRadiosThatRecordNothing() {
    let bare = "<label><input type=\"radio\" name=\"pair\" value=\"a\"> A</label><label><input type=\"radio\" name=\"pair\" value=\"b\"> B</label>"
    let unrecorded = { (html: String) in Lint(kitCSS: "").run(html: html).filter { $0.text.hasPrefix("radios without `data-record`") } }
    #expect(unrecorded(bare).map(\.line) == [1])
    #expect(unrecorded("<input name=\"pair\" type=\"radio\" value=\"a\">").count == 1)
    #expect(unrecorded("<form data-record=\"pair\">\(bare)</form>").isEmpty)
    #expect(unrecorded("<input type=\"radio\" name=\"pair\" data-record=\"pair\">").isEmpty)
    #expect(unrecorded(bare + "<script>bridge.set('pair', 'a')</script>").isEmpty)
}

private let kitOfShapes = ".options { } .draft { } .bars { } .bar { }"

@Test func lintNamesAParagraphWall() {
    let long = Array(repeating: "lorem", count: 45).joined(separator: " ")
    let texts = Lint(kitCSS: kitOfShapes).run(html: "<body>\n<p>\(long)</p>\n<ul><li>short item</li><li>\(long)</li></ul>\n<p>One line.</p>").map(\.text)
    #expect(texts.filter { $0.hasPrefix("45 words in one block") }.count == 2)
}

@Test func lintLeavesDraftsAndCodeAlone() {
    let long = Array(repeating: "lorem", count: 300).joined(separator: " ")
    let page = """
    <body>
    <pre class="draft" id="draft">\(long)</pre>
    <div id="mail"><p>\(long)</p></div><button data-copy="#mail">Copy</button>
    <pre><code class="language-js">\(long)</code></pre>
    <textarea data-record="note">\(long)</textarea>
    </body>
    """
    #expect(Lint(kitCSS: kitOfShapes).run(html: page).isEmpty)
}

@Test func lintCountsWordsFoldedIntoDetails() {
    let long = Array(repeating: "lorem", count: 30).joined(separator: " ")
    let page = "<body>\n<details><summary>Analysis</summary>" + String(repeating: "<p>\(long)</p>", count: 10) + "</details>"
    #expect(Lint(kitCSS: kitOfShapes).run(html: page).contains { $0.level == .error && $0.text.hasPrefix("301 words and nothing drawn") })
}

@Test func lintWeighsWordsAgainstPictures() {
    let para = "<p>" + Array(repeating: "lorem", count: 30).joined(separator: " ") + "</p>\n"
    let prose = "<body>\n" + String(repeating: para, count: 10)
    let image = "<img src=\"/a.png\" alt=\"\">"
    #expect(Lint(kitCSS: kitOfShapes).run(html: prose).contains { $0.level == .error && $0.text.hasPrefix("300 words and nothing drawn") })
    #expect(Lint(kitCSS: kitOfShapes).run(html: prose + image).contains { $0.text.hasPrefix("300 words for 1 picture") })
    #expect(!Lint(kitCSS: kitOfShapes).run(html: prose + String(repeating: image, count: 3)).contains { $0.text.contains("300 words") })
    let item = "<h3>Lorem ipsum dolor sit amet</h3><p>Lorem ipsum dolor sit amet, consectetur adipiscing elit sed.</p>\(image)\(image)\n"
    #expect(Lint(kitCSS: kitOfShapes).run(html: "<body>\n" + String(repeating: item, count: 50)).isEmpty)
    #expect(Lint(kitCSS: kitOfShapes).run(html: Array(repeating: "lorem", count: 300).joined(separator: " ")).isEmpty)
}

@Test func lintCountsADataTableAsAPictureAndOnlyItsRemarksAsWords() {
    let row = "<tr><th>Lorem ipsum dolor</th><td>Sit amet</td><td>12 kWh</td><td>Consectetur adipiscing</td></tr>"
    let table = "<body>\n<table class=\"data\">" + String(repeating: row, count: 200) + "</table>"
    #expect(!Lint(kitCSS: kitOfShapes).run(html: table).contains { $0.text.contains("words") })
    let remark = "<tr><th>Lorem</th><td class=\"remark\">" + Array(repeating: "lorem", count: 30).joined(separator: " ") + "</td></tr>"
    #expect(Lint(kitCSS: kitOfShapes).run(html: "<body>\n<table class=\"data\">" + String(repeating: remark, count: 10) + "</table>").contains { $0.text.hasPrefix("300 words for 1 picture") })
}

@Test func lintCountsCalloutsWithAPillAsText() {
    let kit = kitOfShapes + " .card { background: Canvas; } .pill { border: 1px solid; }"
    let card = "<div class=\"card\"><span class=\"pill\">new</span><p>" + Array(repeating: "lorem", count: 30).joined(separator: " ") + "</p></div>\n"
    #expect(Lint(kitCSS: "").run(html: "<style>\(kit)</style><body>\n" + String(repeating: card, count: 6)).contains { $0.text.hasPrefix("186 words and nothing drawn") })
}

@Test func lintNamesADrawingMadeOfWords() {
    let label = "<rect/><text>Lorem ipsum dolor sit amet consectetur</text>"
    #expect(Lint(kitCSS: "").run(html: "<body>\n<svg>" + String(repeating: label, count: 6) + "</svg>").contains { $0.text.hasPrefix("this drawing is mostly words") })
    #expect(!Lint(kitCSS: "").run(html: "<body>\n<svg>" + String(repeating: "<rect/><text>Lorem</text>", count: 6) + "</svg>").contains { $0.text.hasPrefix("this drawing is mostly words") })
}

@Test func lintRefusesAPlanInMarkdownProse() {
    let prose = Array(repeating: "Lorem ipsum dolor sit amet.", count: 30).joined(separator: " ")
    #expect(Lint(kitCSS: "").run(markdown: "# Plan\n\n\(prose)", name: "stories-plan.md").contains { $0.level == .error })
    #expect(Lint(kitCSS: "").run(markdown: "# Plan\n\n![shot](/a.png)\n\n\(prose)", name: "stories-plan.md").isEmpty)
    #expect(Lint(kitCSS: "").run(markdown: "# Notes\n\n\(prose)", name: "notes.md").isEmpty)
}

@Test func lintNamesTextOnlyOptionCards() {
    let card = { (v: String, extra: String) in "<div data-record=\"layout\" data-value=\"\(v)\">\(extra)<strong>\(v)</strong> Three columns at desktop, one at phone width. Titles wrap to two lines on 12 entries.</div>" }
    let plain = "<body><div class=\"options\">\n" + card("grid", "") + "\n" + card("list", "") + "</div>"
    let shown = "<body><div class=\"options\">\n" + card("grid", "<img src=\"/g.png\" alt=\"\">") + "\n" + card("list", "<img src=\"/l.png\" alt=\"\">") + "</div>"
    let short = "<body><div class=\"options\"><div data-record=\"layout\" data-value=\"grid\"><strong>Grid</strong> Three columns.</div></div>"
    let found = Lint(kitCSS: kitOfShapes).run(html: plain).filter { $0.text.hasPrefix("option cards that are only text") }
    #expect(found.count == 1 && found.first?.line == 2)
    #expect(!Lint(kitCSS: kitOfShapes).run(html: shown).contains { $0.text.hasPrefix("option cards that are only text") })
    #expect(Lint(kitCSS: kitOfShapes).run(html: short).isEmpty)
}

@Test func lintRefusesOptionsThatCannotRecord() {
    let split = "<body>\n<div class=\"options\" data-record=\"nav\">\n<button data-value=\"nav\">nav</button><button data-value=\"ul\">ul</button></div>"
    let found = Lint(kitCSS: kitOfShapes).run(html: split).filter { $0.text.contains("records nothing") }
    #expect(found.count == 1 && found.first?.level == .error && found.first?.line == 3 && found.first?.text.contains("data-record=\"nav\" data-value=\"nav\"") == true)
    let whole = "<body><div class=\"options\"><button data-record=\"nav\" data-value=\"nav\">nav</button></div>"
    #expect(Lint(kitCSS: kitOfShapes).run(html: whole).isEmpty)
    let own = "<body><div><button data-value=\"a\">a</button></div><select data-record=\"s\"><option value=\"a\">a</option></select>"
    #expect(Lint(kitCSS: kitOfShapes).run(html: own).isEmpty)
}

@Test func lintNamesTextOnlyCheckboxAndRadioCards() {
    let prose = "Nothing references it and the README already says so. It is still compiled into every build."
    let checkboxes = "<body><div data-record=\"cuts\" class=\"options stack\">\n<label><input type=\"checkbox\" value=\"logo\"><strong>Logo</strong> \(prose)</label>\n<label><input type=\"checkbox\" value=\"alpha\"><strong>Alpha</strong> \(prose)</label>\n</div>"
    let radios = "<body><fieldset class=\"options\">\n<div><input type=\"radio\" name=\"c\" id=\"a\" value=\"a\" data-record=\"c\"><label for=\"a\">A</label><span>\(prose)</span></div>\n</fieldset>"
    for page in [checkboxes, radios] {
        let found = Lint(kitCSS: kitOfShapes).run(html: page).filter { $0.text.hasPrefix("option cards that are only text") }
        #expect(found.count == 1 && found.first?.line == 2)
    }
    let shown = checkboxes.replacingOccurrences(of: "</strong>", with: "</strong><img src=\"/a.png\" alt=\"\">")
    #expect(!Lint(kitCSS: kitOfShapes).run(html: shown).contains { $0.text.hasPrefix("option cards that are only text") })
    let diffed = checkboxes.replacingOccurrences(of: "</strong>", with: "</strong><pre><code class=\"language-diff\">- let logo = load()</code></pre>")
    #expect(!Lint(kitCSS: kitOfShapes).run(html: diffed).contains { $0.text.hasPrefix("option cards that are only text") })
    let short = "<body><div data-record=\"cuts\" class=\"options\"><label><input type=\"checkbox\" value=\"a\"><strong>Logo</strong> unused, 4 lines</label><label><input type=\"checkbox\" value=\"b\"><strong>Alpha</strong> two knobs</label></div>"
    #expect(Lint(kitCSS: kitOfShapes).run(html: short).isEmpty)
}

@Test func lintLeavesTextDrawnInAMockupAlone() {
    let hero = "<div class=\"hero\"><h3>Find your quiet place in the mountains</h3><p>Cabins in the Alps, booked in minutes, with breakfast and a sauna and a view of the lake from every window</p><span class=\"cta\">See cabins</span><nav>Home Cabins Prices About Contact</nav></div>"
    let style = "<style>.hero { aspect-ratio: 16 / 9; position: relative } .cta { background: var(--bridge-accent) }</style>"
    let page = "<body>\(style)<div class=\"options\"><div data-record=\"a\" data-value=\"left\"><strong>Left</strong>\(hero)Text stays on the dark sky.</div></div>"
    #expect(!Lint(kitCSS: kitOfShapes).run(html: page).contains { $0.text.contains("words in one block") })
    let long = Array(repeating: "lorem", count: 45).joined(separator: " ")
    let callout = "<body><style>.note { background: var(--bridge-panel); padding: 8px }</style><div class=\"note\"><p>\(long)</p></div>"
    #expect(Lint(kitCSS: kitOfShapes).run(html: callout).contains { $0.text.hasPrefix("45 words in one block") })
}

@Test func lintTakesAPreviewDrawnByThePagesOwnStyleAsEvidence() {
    let card = { (v: String) in "<div data-record=\"palette\" data-value=\"\(v)\"><strong>\(v)</strong> Warm browns on flour cream, the colour of the bread itself, safe but less distinctive.<div class=\"site\"><b>Brot</b><span class=\"site-btn\">Order</span></div></div>" }
    let page = "<body><style>.site { background: var(--bg); border: 1px solid var(--bridge-line) } .site-btn { background: var(--bridge-accent) }</style><div class=\"options\">\(card("roggen"))\(card("salbei"))</div>"
    #expect(!Lint(kitCSS: kitOfShapes).run(html: page).contains { $0.text.hasPrefix("option cards that are only text") })
    let unstyled = page.replacingOccurrences(of: "background: var(--bg); border: 1px solid var(--bridge-line)", with: "padding: 4px").replacingOccurrences(of: ".site-btn { background: var(--bridge-accent) }", with: "")
    #expect(Lint(kitCSS: kitOfShapes).run(html: unstyled).contains { $0.text.hasPrefix("option cards that are only text") })
}

@Test func lintReadsEscapedMarkupAsText() {
    let page = """
    <style>.card { padding: 4px }</style>
    <pre><code class="language-html">&lt;div class="shot card"&gt;&lt;p style="color: #333"&gt;x&lt;/p&gt;&lt;/div&gt;</code></pre>
    <p>Write <code>&lt;span class="whatever"&gt;</code> in the template.</p>
    <p>Give the button class="primary" and the list class="bullets".</p>
    <div class="faint">y</div>
    """
    let texts = Lint(kitCSS: ".card { } .muted { }").run(html: page).map(\.text)
    #expect(texts.count == 1 && texts.first?.hasPrefix("`.faint` styles nothing") == true)
}

@Test func sessionLifeAndTitleFollowClaudeCode() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-sessions-\(UUID().uuidString)")
    let own = ClaudeSessions.dir
    ClaudeSessions.dir = dir
    defer { ClaudeSessions.dir = own; try? FileManager.default.removeItem(at: dir) }
    func register(_ pid: Int32, _ session: String, _ status: String) throws {
        let entry: [String: Any] = ["pid": Int(pid), "sessionId": session, "cwd": "/tmp", "status": status, "messagingSocketPath": "/tmp/x.sock"]
        try JSONSerialization.data(withJSONObject: entry).write(to: dir.appendingPathComponent("\(pid).json"))
    }
    #expect(ClaudeSessions.life(of: "s") == .unknown)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try register(getpid(), "s", "idle")
    #expect(ClaudeSessions.life(of: "s") == .idle)
    #expect(ClaudeSessions.life(of: "other") == .gone)
    try register(getpid(), "s", "busy")
    #expect(ClaudeSessions.life(of: "s") == .working)
    #expect(ClaudeSessions.live()["s"]?.socket == "/tmp/x.sock")
    try register(999_999, "dead", "idle")
    #expect(ClaudeSessions.life(of: "dead") == .gone)
    let folder = dir.deletingLastPathComponent().appendingPathComponent("projects/-Users-me-Work-site-test")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try "{\"type\":\"ai-title\",\"aiTitle\":\"First\"}\n{\"type\":\"ai-title\",\"aiTitle\":\"Latest\"}\n".write(to: folder.appendingPathComponent("s1.jsonl"), atomically: true, encoding: .utf8)
    let live = { (named: Bool) in ClaudeSessions.Live(pid: 1, session: "s1", cwd: "/Users/me/Work/site.test", name: "kirby-select", named: named, life: .idle, socket: "") }
    #expect(ClaudeSessions.title(of: live(true)) == "kirby-select")
    #expect(ClaudeSessions.title(of: live(false)) == "Latest")
}

@Test func theHandOverCarriesTheAnswerAndWhatToRun() {
    var s = Sidecar()
    s.status = "sent"
    s.answers = ["layout": .string("grid")]
    let text = s.handOver("/p/page.html", cli: "bridge")
    #expect(text.hasPrefix("Bridge: The user answered /p/page.html (version 1): {\"layout\":\"grid\"}."))
    #expect(text.hasSuffix("Full answer: `bridge --read /p/page.html`. Act on it, then `bridge --cross /p/page.html`."))
    s.collectedAt = Date()
    #expect(s.handOver("/p/page.html", cli: "bridge").contains("wrote more"))
    s.status = "closed"
    #expect(s.handOver("/p/page.html", cli: "bridge").contains("closed /p/page.html without answering"))
}


@Test func placeGuessesTheProject() {
    let projects = ["bridge", "kirby-foo", "shop"]
    #expect(Place.project(url: "http://kirby-foo.test/panel", window: "Panel", among: projects) == "kirby-foo")
    #expect(Place.project(url: "https://www.Kirby-Foo.test/", window: nil, among: projects) == "kirby-foo")
    #expect(Place.project(url: "https://shop.example.com/", window: "bridge — shop", among: projects) == nil)
    #expect(Place.project(url: nil, window: "Bridge.swift — bridge", among: projects) == "bridge")
    #expect(Place.project(url: nil, window: "bridges and kirby-foobar", among: projects) == nil)
    #expect(Place.key(url: "https://shop.example.com/a", app: "Safari") == "shop.example.com")
    #expect(Place.key(url: "file:///Users/x/a.html", app: "Safari") == "Safari")
    #expect(Place.key(url: nil, app: "Figma") == "Figma")
}

@Test func windowRulesSkipHelpers() {
    let displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 0, y: -1080, width: 1920, height: 1080)]
    #expect(WindowRules.menuBarStrip(title: "", frame: CGRect(x: 0, y: 0, width: 1512, height: 33), displays: displays))
    #expect(WindowRules.menuBarStrip(title: nil, frame: CGRect(x: 0, y: -1080, width: 1920, height: 24), displays: displays))
    #expect(!WindowRules.menuBarStrip(title: "Inbox", frame: CGRect(x: 0, y: 0, width: 1512, height: 33), displays: displays))
    #expect(!WindowRules.menuBarStrip(title: "", frame: CGRect(x: 0, y: 40, width: 300, height: 33), displays: displays))
    let window = CGRect(x: 100, y: 60, width: 900, height: 700)
    #expect(WindowRules.main(layer: 0, alpha: 1, sharing: 1, title: "kirby-foo", frame: window, displays: displays))
    #expect(!WindowRules.main(layer: 3, alpha: 1, sharing: 1, title: "Palette", frame: window, displays: displays))
    #expect(!WindowRules.main(layer: 0, alpha: 0, sharing: 1, title: "", frame: window, displays: displays))
    #expect(!WindowRules.main(layer: 0, alpha: 1, sharing: 0, title: "Passwords", frame: window, displays: displays))
    #expect(!WindowRules.main(layer: 0, alpha: 1, sharing: 1, title: "", frame: CGRect(x: 0, y: 0, width: 500, height: 500).offsetBy(dx: -600, dy: 0).insetBy(dx: 220, dy: 220), displays: displays))
    #expect(!WindowRules.main(layer: 0, alpha: 1, sharing: 1, title: "", frame: CGRect(x: 0, y: 0, width: 1512, height: 33), displays: displays))
    #expect(WindowRules.overlay(layer: 23, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), displays: displays))
    #expect(!WindowRules.overlay(layer: 23, frame: CGRect(x: 1100, y: 40, width: 380, height: 90), displays: displays))
    #expect(!WindowRules.overlay(layer: 0, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), displays: displays))
}

@Test func savedElementsAnswerWithTheSmallestOneUnderThePointer() {
    let window = SavedElement(frame: CGRect(x: 100, y: 100, width: 700, height: 300), role: "window", label: "Alfred")
    let bar = SavedElement(frame: CGRect(x: 100, y: 350, width: 700, height: 50), role: "group", label: nil)
    let field = SavedElement(frame: CGRect(x: 110, y: 360, width: 140, height: 30), role: "popupbutton", label: "Detect language")
    #expect(SavedElement.innermost(at: CGPoint(x: 120, y: 370), in: [window, bar, field]) == field)
    #expect(SavedElement.innermost(at: CGPoint(x: 600, y: 370), in: [window, field, bar]) == bar)
    #expect(SavedElement.innermost(at: CGPoint(x: 900, y: 370), in: [window, bar, field]) == nil)
}

@Test func lintReadsEveryWayToWriteAClassAndLeavesQuotedScriptAlone() {
    let unknown = { (html: String) in Lint(kitCSS: ".card { }").run(html: html).map(\.text).filter { $0.contains("styles nothing") }.map { String($0.prefix(7)) } }
    #expect(unknown("<div class='lone'>x</div>") == ["`.lone`"])
    #expect(unknown("<div class=bare>x</div><p class=card>y</p>") == ["`.bare`"])
    #expect(unknown("<pre><code class=\"language-js\">el.classList.add('open'); el.className = \"shut\";</code></pre>").isEmpty)
    #expect(unknown("<script>el.classList.add('open')</script>") == ["`.open`"])
}

@Test func pagesFolderIsTheFirstFolderUnderPages() {
    let pages = Paths.pages.path
    #expect(Paths.pagesFolder(of: pages + "/Bramlage/angebot.html") == pages + "/Bramlage")
    #expect(Paths.pagesFolder(of: pages + "/Bramlage/shots/mail.png") == pages + "/Bramlage")
    #expect(Paths.pagesFolder(of: pages + "/loose.html") == nil)
    #expect(Paths.pagesFolder(of: "/Users/x/Desktop/draft.txt") == nil)
}

@Test func aVisitorsNameComesFromTheHeaderOrTheLogin() {
    #expect(Person.firstName("Yoshie Example", login: "y@example.com") == "Yoshie")
    #expect(Person.firstName("=?utf-8?q?J=C3=BCrgen_M=C3=BCller?=", login: "j@example.com") == "Jürgen")
    #expect(Person.firstName("=?utf-8?b?SsO8cmdlbg==?=", login: "j@example.com") == "Jürgen")
    #expect(Person.firstName(nil, login: "mika@example.com") == "mika")
    #expect(Person.firstName("", login: "mika@example.com") == "mika")
    #expect(Person.firstName("The\u{a0}user", login: "x@example.com") == "The")
    #expect(Person.firstName("A\u{0}b\nc", login: "x@example.com") == "Ab")
}

@Test func twoPeopleWithOneNameAreToldApart() {
    var s = Sidecar()
    s.people = ["a@x.com": Person(name: "Alex", colour: 1), "b@x.com": Person(name: "Alex", colour: 2), "m@x.com": Person(name: "Mika", colour: 3)]
    #expect(s.name(of: "a@x.com") == "Alex (a@x.com)")
    #expect(s.name(of: "m@x.com") == "Mika")
}

@Test func aVisitorsAnswerIsHandedOverUnderTheirName() throws {
    var s = Sidecar()
    var yoshie = Person(name: "Yoshie", colour: 1)
    yoshie.answers = ["layout": .string("grid")]
    yoshie.sentAt = Date()
    s.people = ["y@example.com": yoshie]
    let handOver = { (sidecar: Sidecar) in sidecar.handOver("/p/page.html", from: "y@example.com", owner: "Thomas", cli: "bridge") }
    #expect(handOver(s).hasPrefix("Bridge: Yoshie answered /p/page.html (version 1): {\"layout\":\"grid\"}."))
    #expect(handOver(s).contains("Thomas has not picked anything yet."))
    #expect(handOver(s).contains("only cross it once Thomas has answered too"))
    s.answers = ["layout": .string("list")]
    s.status = "sent"
    #expect(handOver(s).contains("Thomas has answered {\"layout\":\"list\"}."))
    #expect(handOver(s).hasSuffix("then `bridge --cross /p/page.html`."))
    #expect(!handOver(s).contains("y@example.com"))
    #expect(s.handOver("/p/page.html", cli: "bridge").contains("Yoshie has answered {\"layout\":\"grid\"}."))
    let decoder = JSONDecoder(), encoder = JSONEncoder()
    #expect(try decoder.decode(Sidecar.self, from: encoder.encode(s)).people == s.people)
}

@Test func aPersonWaitsForTheAgentUntilCollected() {
    var person = Person(name: "Yoshie", colour: 1)
    #expect(!person.waitsForAgent)
    person.sentAt = Date()
    #expect(person.waitsForAgent)
    person.collectedAt = Date().addingTimeInterval(1)
    #expect(!person.waitsForAgent)
}
