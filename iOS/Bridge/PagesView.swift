import SwiftUI

enum Route: Hashable {
    case scope(String)
    case page(Entry)
}

struct PagesView: View {
    let library: Library
    @AppStorage("scope") private var scopeID = "waiting"
    @State private var path: [Route] = []
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section { ForEach(library.scopes.filter { !$0.isProject }, content: row) }
                Section("Projects") { ForEach(library.scopes.filter(\.isProject), content: row) }
            }
            .overlay { unreachable(library.reach) }
            .refreshable { await library.load() }
            .navigationTitle("Lists")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .scope(let id): ScopeView(library: library, id: id)
                case .page(let entry):
                    if let url = library.url(of: entry) {
                        PageView(url: url, server: library.server, title: entry.title).onAppear { library.read(entry) }
                    }
                }
            }
        }
        .onAppear { if path.isEmpty { path = [.scope(scopeID)] } }
        .onChange(of: path) { if case .scope(let id) = path.first { scopeID = id } }
        .task { await library.listen() }
        .onChange(of: phase) { if phase == .active { Task { await library.load() } } }
    }

    private func row(_ scope: Scope) -> some View {
        NavigationLink(value: Route.scope(scope.id)) {
            LabeledContent {
                if scope.count > 0 { Text(scope.count, format: .number).monospacedDigit() }
            } label: {
                Label(scope.name, systemImage: Self.symbol(scope.icon))
            }
        }
    }

    static func symbol(_ icon: String) -> String {
        ["waiting": "tray", "all": "tray.2", "earlier": "clock", "folder": "folder", "doc": "doc"][icon] ?? "folder"
    }
}

@ViewBuilder func unreachable(_ reach: Library.Reach) -> some View {
    switch reach {
    case .asleep: ContentUnavailableView("The Mac is asleep", systemImage: "moon", description: Text("Pages come back when it wakes.")).background(.background)
    case .closed: ContentUnavailableView("Bridge isn’t open on the Mac", systemImage: "moon", description: Text("Pages come back when it opens.")).background(.background)
    default: EmptyView()
    }
}

struct ScopeView: View {
    let library: Library
    let id: String
    @State private var query = ""

    private var scope: Scope? { library.scopes.first { $0.id == id } }

    private var shown: [Entry] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return library.pages(in: scope) }
        return library.pages(in: library.scopes.first { $0.id == "all" }).filter { $0.title.localizedStandardContains(words) || $0.project.localizedStandardContains(words) }
    }

    var body: some View {
        List {
            ForEach(shown) { entry in
                NavigationLink(value: Route.page(entry)) { Row(entry: entry, project: query.isEmpty && scope?.isProject == true ? nil : entry.project) }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(entry.crossed ? "Uncross" : "Cross Off", systemImage: entry.crossed ? "arrow.uturn.backward" : "checkmark") { withAnimation { library.cross(entry) } }
                            .tint(Color(uiColor: .systemGray))
                        Button("Remove", systemImage: "trash", role: .destructive) { withAnimation { library.remove(entry) } }
                    }
            }
        }
        .listStyle(.plain)
        .overlay { empty }
        .overlay { unreachable(library.reach) }
        .refreshable { await library.load() }
        .navigationTitle(scope?.name ?? "")
        .searchable(text: $query, prompt: "Pages and Projects")
        .overlay(alignment: .bottom) { undo }
    }

    @ViewBuilder private var empty: some View {
        if library.reach != .loading && shown.isEmpty {
            if query.isEmpty { ContentUnavailableView("No Pages", systemImage: "tray") } else { ContentUnavailableView.search(text: query) }
        }
    }

    @ViewBuilder private var undo: some View {
        if let undo = library.undo {
            HStack(spacing: 16) {
                Text(undo.label)
                Button("Undo") { withAnimation { library.revert() } }.bold()
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .frame(height: 48)
            .glassEffect()
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: undo) {
                try? await Task.sleep(for: .seconds(5))
                withAnimation { if library.undo == undo { library.undo = nil } }
            }
        }
    }
}

struct Row: View {
    let entry: Entry
    let project: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(entry.title)
                    .strikethrough(entry.crossed)
                    .foregroundStyle(entry.crossed ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(Self.ago(entry.presented))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            if let project {
                Text(project)
                    .font(.subheadline)
                    .foregroundStyle(entry.crossed ? .tertiary : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 18)
        .overlay(alignment: .topLeading) {
            if entry.state == "unread" {
                Circle().fill(Self.colour(entry.agent)).frame(width: 10, height: 10).offset(y: 6)
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 18 }
        .accessibilityElement(children: .combine)
        .accessibilityValue(["unread": "unread", "sent": "sent"][entry.state] ?? "")
    }

    static let agents: [(light: UInt32, dark: UInt32)] = [
        (0xff2d55, 0xff375f), (0x34c759, 0x30d158), (0xaf52de, 0xbf5af2), (0x30b0c7, 0x40c8e0),
        (0xff3b30, 0xff453a), (0x5856d6, 0x5e5ce6), (0x00c7be, 0x63e6e2), (0xa2845e, 0xac8e68),
    ]

    static func colour(_ agent: Int) -> Color {
        guard agents.indices.contains(agent - 1) else { return .accentColor }
        let pair = agents[agent - 1]
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: pair.dark) : UIColor(hex: pair.light) })
    }

    static func ago(_ date: Date, from now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}
